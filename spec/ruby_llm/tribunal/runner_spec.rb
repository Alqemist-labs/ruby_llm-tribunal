# frozen_string_literal: true

RSpec.describe RubyLLM::Tribunal::Runner do
  let(:test_case) { RubyLLM::Tribunal::TestCase.new(input: 'Return policy?', actual_output: 'Within 30 days.') }
  let(:judge_error) { ->(_model, _messages, _opts) { [:error, 'Unknown model'] } }

  describe '.run_case' do
    it 'passes when every assertion passes' do
      result = described_class.run_case(test_case, [[:contains, { value: '30 days' }]])

      expect(result).to include(status: :passed, failures: [], execution_error: false, actual_output: 'Within 30 days.')
    end

    it 'lists failed assertions with their reason' do
      result = described_class.run_case(test_case, [[:contains, { value: '60 days' }]])

      expect(result[:status]).to eq(:failed)
      expect(result[:failures]).to eq([[:contains, 'Output missing: ["60 days"]']])
      expect(result[:execution_error]).to be(false)
    end

    it 'fails the case when an assertion returns an error' do
      test_case = RubyLLM::Tribunal::TestCase.new(input: 'Q', actual_output: 'A', context: ['C'])

      result = described_class.run_case(test_case, [[:faithful, { llm: judge_error }]])

      expect(result[:status]).to eq(:failed)
      expect(result[:execution_error]).to be(true)
      expect(result[:failures]).to eq([[:faithful, 'error: Unknown model']])
    end

    it 'gets the output from a callable provider' do
      provider = ->(tc) { "Answer to #{tc.input}" }

      result = described_class.run_case(test_case, [[:contains, { value: 'Answer to' }]], provider:)

      expect(result[:status]).to eq(:passed)
      expect(result[:actual_output]).to eq('Answer to Return policy?')
    end

    it 'accepts a [module, method] provider' do
      app = Module.new { def self.reply(_test_case) = 'From the module' }

      result = described_class.run_case(test_case, [[:contains, { value: 'module' }]], provider: [app, :reply])

      expect(result[:status]).to eq(:passed)
    end

    it 'calls a private module method, as the rake task always did' do
      app = Module.new do
        def self.reply(_test_case) = 'From a private method'
        private_class_method :reply
      end

      result = described_class.run_case(test_case, [[:contains, { value: 'private' }]], provider: [app, :reply])

      expect(result[:status]).to eq(:passed)
    end

    it 'labels an exception raised while evaluating as an assertions error' do
      allow(RubyLLM::Tribunal::Assertions).to receive(:evaluate_all).and_raise('boom')

      result = described_class.run_case(test_case, [[:contains, { value: 'x' }]])

      expect(result).to include(status: :failed, execution_error: true, failures: [[:assertions, 'error: boom']])
    end

    it 'records a provider exception as an execution error' do
      provider = ->(_tc) { raise 'timeout' }

      result = described_class.run_case(test_case, [[:contains, { value: 'x' }]], provider:)

      expect(result).to include(status: :failed, execution_error: true, failures: [[:provider, 'error: timeout']])
    end

    it 'keeps a case without output and without provider as passed with no results' do
      no_output = RubyLLM::Tribunal::TestCase.new(input: 'Q')

      result = described_class.run_case(no_output, [[:contains, { value: 'x' }]])

      expect(result).to include(status: :passed, results: {}, execution_error: false)
    end

    it 'fails a case without output when an output is required' do
      result = described_class.run_case(test_case, [[:contains, { value: 'x' }]], provider: ->(_tc) {}, require_output: true)

      expect(result).to include(status: :failed, execution_error: true, failures: [[:output, 'error: no output to evaluate']])
    end
  end

  describe '.aggregate' do
    it 'counts passed, failed and errored cases' do
      cases = [
        { status: :passed, results: { contains: [:pass, {}] }, execution_error: false },
        { status: :failed, results: { contains: [:fail, {}] }, execution_error: false },
        { status: :failed, results: { faithful: [:error, 'x'] }, execution_error: true }
      ]

      summary = described_class.aggregate(cases, 12)[:summary]

      expect(summary).to eq(total: 3, passed: 1, failed: 2, errors: 1, pass_rate: 1 / 3.0, duration_ms: 12)
    end
  end

  describe '.apply_gates' do
    def results(passed:, failed:, errors: 0)
      total = passed + failed
      { summary: { total:, passed:, failed:, errors:, pass_rate: passed.to_f / total } }
    end

    it 'keeps quality failures report-only without threshold or strict mode' do
      expect(described_class.apply_gates(results(passed: 1, failed: 1))).to be(true)
    end

    it 'fails below the threshold' do
      res = results(passed: 1, failed: 1)

      expect(described_class.apply_gates(res, threshold: 0.8)).to be(false)
      expect(res[:summary]).to include(threshold_passed: false, threshold: 0.8, strict: false)
    end

    it 'fails on any failure in strict mode' do
      expect(described_class.apply_gates(results(passed: 9, failed: 1), strict: true)).to be(false)
    end

    it 'always fails when a case errored' do
      expect(described_class.apply_gates(results(passed: 1, failed: 1, errors: 1))).to be(false)
    end
  end

  describe '.apply_gates with group_by' do
    def case_result(category, status)
      { input: "#{category} #{status}", status:, metadata: { 'category' => category } }
    end

    let(:results) do
      cases = [case_result('returns', :passed), case_result('returns', :passed),
               case_result('shipping', :passed), case_result('shipping', :failed)]
      { summary: { total: 4, passed: 3, failed: 1, errors: 0, pass_rate: 0.75 }, cases: }
    end

    it 'reports pass rates per group without a group threshold' do
      expect(described_class.apply_gates(results, group_by: 'category')).to be(true)
      expect(results[:groups]).to eq(
        'returns' => { total: 2, passed: 2, pass_rate: 1.0 },
        'shipping' => { total: 2, passed: 1, pass_rate: 0.5 }
      )
    end

    it 'fails when one group is below the group threshold' do
      passed = described_class.apply_gates(results, threshold: 0.7, group_by: :category, group_threshold: 0.8)

      expect(passed).to be(false)
      expect(results[:groups]['shipping'][:gate_passed]).to be(false)
      expect(results[:summary]).to include(group_by: :category, group_threshold: 0.8, threshold_passed: false)
    end

    it 'groups a false value under "false"' do
      results[:cases] << { input: 'flag', status: :passed, metadata: { 'category' => false } }

      described_class.apply_gates(results, group_by: 'category')

      expect(results[:groups]['false']).to eq(total: 1, passed: 1, pass_rate: 1.0)
    end

    it 'raises when group_threshold comes without group_by' do
      expect { described_class.apply_gates(results, group_threshold: 0.8) }
        .to raise_error(ArgumentError, 'group_threshold requires group_by')
    end

    it 'raises when a case has no value for the field' do
      results[:cases] << { input: 'orphan', status: :passed }

      expect { described_class.apply_gates(results, group_by: 'category') }
        .to raise_error(ArgumentError, /"orphan" has no metadata "category"/)
    end
  end

  describe '.run' do
    it 'loads every file and aggregates the cases' do
      Dir.mktmpdir do |dir|
        path = File.join(dir, 'cases.json')
        File.write(path, JSON.generate([
                                         { input: 'A', actual_output: 'yes', expected: { contains: 'yes' } },
                                         { input: 'B', actual_output: 'no', expected: { contains: 'yes' } }
                                       ]))
        io = StringIO.new

        results = described_class.run([path], log: io)

        expect(io.string).to eq("Loading #{path}...\n")
        expect(results[:summary]).to include(total: 2, passed: 1, failed: 1, errors: 0)
        expect(results[:metrics]).to eq(contains: { passed: 1, total: 2 })
      end
    end

    it 'applies offset then limit across files' do
      Dir.mktmpdir do |dir|
        paths = %w[a b].map do |name|
          File.join(dir, "#{name}.json").tap do |path|
            File.write(path, JSON.generate(%w[1 2].map { |n| { input: "#{name}#{n}", actual_output: 'x', expected: { contains: 'x' } } }))
          end
        end

        results = described_class.run(paths, offset: 1, limit: 2, log: StringIO.new)

        expect(results[:cases].map { |c| c[:input] }).to eq(%w[a2 b1])
      end
    end

    it 'checks the group_by field before calling the provider' do
      Dir.mktmpdir do |dir|
        path = File.join(dir, 'cases.json')
        File.write(path, JSON.generate([{ input: 'orphan', expected: { contains: 'x' } }]))
        calls = 0
        provider = lambda { |_tc|
          calls += 1
          'x'
        }

        expect { described_class.run([path], provider:, group_by: 'category', log: StringIO.new) }
          .to raise_error(ArgumentError, /"orphan" has no metadata "category"/)
        expect(calls).to eq(0)
      end
    end

    it 'rejects invalid options before loading any file' do
      expect { described_class.run(['missing.json'], limit: -1) }.to raise_error(ArgumentError, /limit/)
      expect { described_class.run(['missing.json'], offset: '2') }.to raise_error(ArgumentError, /offset/)
      expect { described_class.run(['missing.json'], pass_rule: :most) }.to raise_error(ArgumentError, /pass_rule|pass rule/i)
    end

    it 'keeps the case metadata in the results' do
      Dir.mktmpdir do |dir|
        path = File.join(dir, 'cases.json')
        File.write(path, JSON.generate([{ input: 'A', actual_output: 'x', metadata: { category: 'returns' }, expected: { contains: 'x' } }]))

        results = described_class.run([path], log: StringIO.new)

        expect(results[:cases].first[:metadata]).to eq('category' => 'returns')
      end
    end
  end
end
