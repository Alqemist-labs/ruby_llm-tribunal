# frozen_string_literal: true

module RubyLLM
  module Tribunal
    # Reduces repeated attempts of one test case into a single result.
    #
    # LLM outputs vary from one call to the next. Running a case several
    # times and applying a pass rule measures that variation instead of
    # hiding it behind one lucky or unlucky answer.
    #
    # Pass rules:
    # - :all       every attempt passes
    # - :any       at least one attempt passes
    # - :majority  more than half of the attempts pass
    # - a Float    minimum share of passing attempts, between 0.0 and 1.0
    #
    # An error in any attempt (judge or provider) fails the result,
    # whatever the pass rule.
    module Sampling
      PASS_RULES = %i[all any majority].freeze

      class << self
        # @param rule [Symbol, String, Numeric] :all, :any, :majority, "majority", 0.8 or "0.8"
        # @return [Symbol, Float]
        # @raise [ArgumentError] for any other value
        def normalize_pass_rule(rule)
          name = rule.to_s.to_sym if rule.is_a?(Symbol) || rule.is_a?(String)
          return name if PASS_RULES.include?(name)

          rate = rule.is_a?(Numeric) ? rule.to_f : Float(rule.to_s, exception: false)
          return rate if rate&.between?(0.0, 1.0)

          raise ArgumentError, "Unsupported pass rule #{rule.inspect}: use :all, :any, :majority or a rate between 0.0 and 1.0"
        end

        # @param passed [Integer] Passing attempts
        # @param repeat [Integer] Total attempts
        # @param rule [Symbol, Float] Normalized pass rule
        # @return [Boolean]
        def passes?(passed, repeat, rule)
          case rule
          when :all then passed == repeat
          when :any then passed >= 1
          when :majority then passed * 2 > repeat
          else passed.to_f / repeat >= rule
          end
        end

        # Reduces the case results of Runner.run_case into one.
        #
        # The output and assertion results come from the last attempt.
        # Status, failures, errors and duration cover every attempt.
        #
        # @param attempts [Array<Hash>] Results of Runner.run_case, in order
        # @param pass_rule [Symbol, String, Numeric]
        # @return [Hash] The last attempt with :status, :failures, :execution_error,
        #   :duration_ms reduced, plus :attempts and :sample
        def reduce(attempts, pass_rule)
          raise ArgumentError, 'attempts must not be empty' if attempts.empty?

          rule = normalize_pass_rule(pass_rule)
          sample = summarize(attempts, rule)
          passed = sample[:errors].zero? && passes?(sample[:passed], sample[:repeat], rule)

          attempts.last.merge(
            status: passed ? :passed : :failed,
            failures: passed ? [] : attempt_failures(attempts),
            execution_error: sample[:errors].positive?,
            duration_ms: attempts.sum { |a| a[:duration_ms].to_i },
            attempts:,
            sample:
          )
        end

        private

        def summarize(attempts, rule)
          repeat = attempts.length
          passed = attempts.count { |a| a[:status] == :passed }

          {
            repeat:,
            pass_rule: rule,
            passed:,
            failed: repeat - passed,
            errors: attempts.count { |a| a[:execution_error] },
            pass_rate: passed.to_f / repeat,
            assertions: assertion_stats(attempts)
          }
        end

        def assertion_stats(attempts)
          attempts
            .flat_map { |a| a[:results].map { |type, (status, _)| [type, status] } }
            .group_by(&:first)
            .transform_values do |entries|
              statuses = entries.map(&:last)
              passed = statuses.count(:pass)
              {
                passed:,
                failed: statuses.length - passed,
                errors: statuses.count(:error),
                pass_rate: passed.to_f / statuses.length
              }
            end
        end

        def attempt_failures(attempts)
          attempts.each_with_index.flat_map do |attempt, index|
            attempt[:failures].map { |type, reason| [type, "Attempt #{index + 1}: #{reason}"] }
          end
        end
      end
    end
  end
end
