# frozen_string_literal: true

module RubyLLM
  module Tribunal
    # Runs dataset files and builds the results hash the reporters format.
    #
    # This is the engine behind `rake tribunal:eval`. It can also be called
    # directly from a script or a CI job.
    #
    # @example
    #   results = RubyLLM::Tribunal::Runner.run(['test/evals/rag.yaml'], provider: ->(tc) { MyApp::RAG.query(tc.input) })
    #   puts RubyLLM::Tribunal::Reporter.format(results, :console)
    module Runner
      class << self
        # Loads the dataset files, runs every case and aggregates the results.
        #
        # @param files [Array<String>] Dataset paths (JSON or YAML)
        # @param provider [#call, Array(Module, Symbol), nil] Produces the output for a test case
        # @param concurrency [Integer] Number of threads (requires the parallel gem)
        # @param repeat [Integer] Attempts per case (see Sampling)
        # @param pass_rule [Symbol, Float] How attempts reduce to one result (see Sampling)
        # @param offset [Integer] Skip this many cases (across all files, in order)
        # @param limit [Integer, nil] Run at most this many cases
        # @param group_by [String, Symbol, nil] Checks before any call that every case has this metadata field
        # @param log [IO] Where loading messages are printed
        # @return [Hash] Results with :summary, :metrics and :cases
        # @raise [ArgumentError] for invalid options or a case missing the group_by field
        def run(files, provider: nil, concurrency: 1, repeat: 1, pass_rule: :all, offset: 0, limit: nil,
                group_by: nil, log: $stdout)
          validate_run_options!(repeat, pass_rule, offset, limit)
          start = now_ms
          cases = files.flat_map do |path|
            log.puts "Loading #{path}..."
            Dataset.load_with_assertions(path)
          end
          cases = cases.drop(offset)
          cases = cases.first(limit) if limit
          cases.map(&:first).each { |tc| group_value(tc.metadata, tc.input, group_by) } if group_by

          results = map_cases(cases, concurrency) do |test_case, assertions|
            if repeat > 1
              run_sampled(test_case, assertions, provider:, repeat:, pass_rule:)
            else
              run_case(test_case, assertions, provider:)
            end
          end

          aggregate(results, now_ms - start)
        end

        # Runs one test case: gets the output from the provider when given,
        # then evaluates the assertions.
        #
        # A case fails when an assertion fails or returns an error, or when
        # the provider or the assertions raise. Errors set :execution_error.
        #
        # A case without output is passed with no results, as datasets
        # without outputs always were. With require_output, it is an error.
        #
        # @return [Hash] { input:, actual_output:, status:, failures:, results:, duration_ms:, execution_error: }
        def run_case(test_case, assertions, provider: nil, require_output: false)
          start = now_ms
          begin
            test_case = test_case.with_output(call_provider(provider, test_case)) if provider
          rescue StandardError => e
            return build_case(test_case, {}, now_ms - start, error: [:provider, e.message])
          end

          if test_case.actual_output.nil?
            error = [:output, 'no output to evaluate'] if require_output
            return build_case(test_case, {}, now_ms - start, error:)
          end

          build_case(test_case, Assertions.evaluate_all(assertions, test_case), now_ms - start)
        rescue StandardError => e
          build_case(test_case, {}, now_ms - start, error: [:assertions, e.message])
        end

        # Runs one test case several times and reduces the attempts with the
        # pass rule. The provider is called again for every attempt.
        #
        # @return [Hash] A run_case result plus :attempts and :sample
        def run_sampled(test_case, assertions, provider: nil, repeat: 1, pass_rule: :all, require_output: false)
          validate_run_options!(repeat, pass_rule, 0, nil)

          attempts = Array.new(repeat) { run_case(test_case, assertions, provider:, require_output:) }
          Sampling.reduce(attempts, pass_rule)
        end

        # Builds the results hash from case results.
        #
        # @param cases [Array<Hash>] Results of run_case
        # @param duration_ms [Integer] Total duration
        # @return [Hash]
        def aggregate(cases, duration_ms)
          passed = cases.count { |c| c[:status] == :passed }
          total = cases.length

          {
            summary: {
              total:,
              passed:,
              failed: total - passed,
              errors: cases.count { |c| c[:execution_error] },
              pass_rate: total.positive? ? passed.to_f / total : 0,
              duration_ms:
            },
            metrics: aggregate_metrics(cases),
            cases:
          }
        end

        # Decides whether the run passes and records the decision in the summary.
        #
        # Without a threshold or strict mode, quality failures are report-only.
        # Errors from a judge or the provider always fail the run.
        #
        # With group_by, cases are grouped by that metadata field and the
        # results gain a :groups entry. With group_threshold as well, every
        # group must reach that pass rate.
        #
        # @param results [Hash] Results of run or aggregate
        # @param threshold [Float, nil] Minimum pass rate
        # @param strict [Boolean] Fail on any failed case
        # @param group_by [String, Symbol, nil] Metadata field to group cases by
        # @param group_threshold [Float, nil] Minimum pass rate in each group
        # @return [Boolean]
        # @raise [ArgumentError] when a case has no value for group_by, or group_threshold comes without group_by
        def apply_gates(results, threshold: nil, strict: false, group_by: nil, group_threshold: nil)
          raise ArgumentError, 'group_threshold requires group_by' if group_threshold && !group_by

          summary = results[:summary]
          passed = if strict
                     summary[:failed].zero?
                   elsif threshold
                     summary[:pass_rate] >= threshold
                   else
                     true
                   end
          passed &&= summary[:errors].to_i.zero?

          if group_by
            results[:groups] = group_results(results[:cases], group_by, group_threshold)
            passed &&= results[:groups].values.all? { |group| group[:gate_passed] != false }
            summary.merge!(group_by:, group_threshold:)
          end

          summary.merge!(threshold_passed: passed, threshold:, strict:)
          passed
        end

        private

        def validate_run_options!(repeat, pass_rule, offset, limit)
          Sampling.normalize_pass_rule(pass_rule)
          raise ArgumentError, "repeat must be a positive Integer, got #{repeat.inspect}" unless repeat.is_a?(Integer) && repeat.positive?
          raise ArgumentError, "offset must be a non-negative Integer, got #{offset.inspect}" unless offset.is_a?(Integer) && offset >= 0
          return if limit.nil? || (limit.is_a?(Integer) && limit >= 0)

          raise ArgumentError, "limit must be a non-negative Integer, got #{limit.inspect}"
        end

        def group_results(cases, field, threshold)
          cases.group_by { |c| group_value(c[:metadata], c[:input], field) }.transform_values do |group|
            passed = group.count { |c| c[:status] == :passed }
            rate = passed.to_f / group.length
            stats = { total: group.length, passed:, pass_rate: rate }
            threshold ? stats.merge(gate_passed: rate >= threshold) : stats
          end
        end

        def group_value(metadata, input, field)
          metadata ||= {}
          key = [field.to_s, field.to_sym].find { |k| metadata.key?(k) }
          return metadata[key].to_s if key && !metadata[key].nil?

          raise ArgumentError, "Case #{input.inspect} has no metadata #{field.to_s.inspect} to group by"
        end

        def map_cases(cases, concurrency, &)
          return cases.map(&) if concurrency <= 1

          begin
            require 'parallel'
          rescue LoadError
            warn "Warning: 'parallel' gem not installed, falling back to sequential execution."
            warn '  Install with: gem install parallel'
            return cases.map(&)
          end

          Parallel.map(cases, in_threads: concurrency, &)
        end

        def call_provider(provider, test_case)
          return provider.call(test_case) if provider.respond_to?(:call)

          mod, method = provider
          mod.send(method, test_case)
        end

        # error: [type, message] for a failure outside the assertion results
        def build_case(test_case, results, duration_ms, error: nil)
          failures = results.filter_map do |type, (status, details)|
            case status
            when :pass then nil
            when :fail then [type, details[:reason]]
            else [type, "error: #{one_line(details)}"]
            end
          end
          failures << [error.first, "error: #{one_line(error.last)}"] if error

          {
            input: test_case.input,
            actual_output: test_case.actual_output,
            status: failures.empty? ? :passed : :failed,
            failures:,
            results:,
            duration_ms:,
            execution_error: !error.nil? || results.any? { |_type, (status, _)| status == :error },
            metadata: test_case.metadata
          }.compact
        end

        def one_line(message)
          message.to_s.gsub(/\s+/, ' ').strip
        end

        def aggregate_metrics(cases)
          cases
            .flat_map { |c| c[:results].map { |type, result| [type, result.first == :pass] } }
            .group_by(&:first)
            .transform_values do |results|
              { passed: results.count { |_, passed| passed }, total: results.length }
            end
        end

        def now_ms
          Process.clock_gettime(Process::CLOCK_MONOTONIC, :millisecond)
        end
      end
    end
  end
end
