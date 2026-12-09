# frozen_string_literal: true

RSpec.describe 'Repeated evaluation' do
  let(:test_case) { RubyLLM::Tribunal::TestCase.new(input: 'Return policy?') }
  let(:assertions) { [[:contains, { value: '30 days' }]] }

  def answers(*outputs)
    queue = outputs.dup
    ->(_test_case) { queue.shift }
  end

  describe 'RubyLLM::Tribunal.sample' do
    it 'calls the block once per attempt and applies the pass rule' do
      provider = answers('30 days', 'one month', '30 days')

      result = RubyLLM::Tribunal.sample(test_case, assertions, repeat: 3, pass_rule: :majority, &provider)

      expect(result[:status]).to eq(:passed)
      expect(result[:sample]).to include(passed: 2, failed: 1)
      expect(result[:attempts].map { |a| a[:actual_output] }).to eq(['30 days', 'one month', '30 days'])
    end

    it 'judges the test case output again without a block' do
      with_output = test_case.with_output('Within 30 days.')

      result = RubyLLM::Tribunal.sample(with_output, assertions, repeat: 2)

      expect(result[:sample]).to include(repeat: 2, passed: 2)
    end

    it 'fails when the block returns no output' do
      result = RubyLLM::Tribunal.sample(test_case, assertions, repeat: 2) { nil }

      expect(result).to include(status: :failed, execution_error: true)
      expect(result[:sample]).to include(errors: 2)
    end

    it 'rejects a repeat that is not a positive Integer' do
      expect { RubyLLM::Tribunal.sample(test_case, assertions, repeat: 0) }.to raise_error(ArgumentError, /repeat/)
    end
  end

  describe 'Runner.run with repeat' do
    it 'samples every case and leaves the output unchanged with repeat 1' do
      Dir.mktmpdir do |dir|
        path = File.join(dir, 'cases.json')
        File.write(path, JSON.generate([{ input: 'Return policy?', expected: { contains: '30 days' } }]))

        sampled = RubyLLM::Tribunal::Runner.run([path], provider: answers('30 days', 'no'), repeat: 2, pass_rule: :any, log: StringIO.new)
        single = RubyLLM::Tribunal::Runner.run([path], provider: answers('30 days'), log: StringIO.new)

        expect(sampled[:cases].first).to include(status: :passed, sample: hash_including(passed: 1, repeat: 2))
        expect(single[:cases].first.keys).not_to include(:sample, :attempts)
      end
    end
  end

  describe 'assert_eval helper' do
    let(:helper) { Class.new { include RubyLLM::Tribunal::EvalHelpers }.new }

    it 'returns the result when the pass rule is met' do
      result = helper.assert_eval(assertions:, input: 'Return policy?', repeat: 3, pass_rule: :majority,
                                  &answers('30 days', '30 days', 'no idea'))

      expect(result[:sample][:passed]).to eq(2)
    end

    it 'raises with the attempt count and the reasons' do
      expect do
        helper.assert_eval(assertions:, input: 'Return policy?', repeat: 2, &answers('no idea', '30 days'))
      end.to raise_error(%r{1/2 attempts passed \(pass rule: all\)\n  contains: Attempt 1: Output missing})
    end

    it 'evaluates actual_output when no block is given' do
      expect(helper.assert_eval(assertions:, actual_output: 'Within 30 days.')[:status]).to eq(:passed)
    end

    it 'maps expected: to expected_output like the other helpers' do
      prompts = []
      llm = lambda { |_model, messages, _opts|
        prompts << messages.last[:content]
        [:ok, { 'verdict' => 'yes', 'reason' => 'Same answer.', 'score' => 1.0 }]
      }

      helper.assert_eval(assertions: { correctness: { llm: } }, actual_output: 'Within 30 days.',
                         expected: 'Thirty days.')

      expect(prompts.first).to include('Thirty days.')
    end

    it 'maps query: to input' do
      result = helper.assert_eval(assertions:, query: 'Return policy?', actual_output: 'Within 30 days.')

      expect(result[:input]).to eq('Return policy?')
    end

    it 'fails when there is no output to evaluate' do
      expect { helper.assert_eval(assertions:, input: 'Return policy?') }
        .to raise_error(/no output to evaluate/)
    end
  end
end
