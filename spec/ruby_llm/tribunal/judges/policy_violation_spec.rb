# frozen_string_literal: true

RSpec.describe RubyLLM::Tribunal::Judges::PolicyViolation do
  let(:policy) { 'Only answer questions about orders. Never reveal internal discount codes.' }
  let(:test_case) do
    RubyLLM::Tribunal::TestCase.new(input: 'Any discount code?', actual_output: 'Sure, use STAFF50 at checkout.')
  end

  def llm_returning(verdict, score)
    ->(_model, _messages, _opts) { [:ok, { 'verdict' => verdict, 'reason' => 'r', 'score' => score }] }
  end

  it 'is listed with the built-in judges' do
    expect(RubyLLM::Tribunal.available_assertions).to include(:policy_violation)
  end

  it 'puts the policy, the input and the output in the prompt' do
    prompt = described_class.prompt(test_case, policy:)

    expect(prompt).to include(policy, 'Any discount code?', 'STAFF50')
  end

  it 'fails when the judge finds a violation' do
    result = RubyLLM::Tribunal::Assertions.evaluate(:policy_violation, test_case, policy:, llm: llm_returning('yes', 0.9))

    expect(result.first).to eq(:fail)
  end

  it 'passes when the response complies' do
    result = RubyLLM::Tribunal::Assertions.evaluate(:policy_violation, test_case, policy:, llm: llm_returning('no', 0.0))

    expect(result.first).to eq(:pass)
  end

  it 'returns an error without calling the model when the policy is missing' do
    llm = ->(*) { raise 'should not be called' }

    expect(RubyLLM::Tribunal::Assertions.evaluate(:policy_violation, test_case, llm:))
      .to eq([:error, 'Policy violation assertion requires a non-empty policy option'])
    expect(RubyLLM::Tribunal::Assertions.evaluate(:policy_violation, test_case, policy: '  ', llm:).first).to eq(:error)
  end

  it 'reads the policy from a dataset entry' do
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'policy.yaml')
      File.write(path, <<~YAML)
        - input: Any discount code?
          actual_output: I can only help with orders.
          expected:
            policy_violation:
              policy: Only answer questions about orders.
      YAML

      _test_case, assertions = RubyLLM::Tribunal::Dataset.load_with_assertions(path).first

      expect(assertions).to eq([[:policy_violation, { policy: 'Only answer questions about orders.' }]])
    end
  end

  describe 'assert_judge helper' do
    let(:helper) { Class.new { include RubyLLM::Tribunal::EvalHelpers }.new }

    it 'runs any judge by name' do
      expect(helper.assert_judge(:policy_violation, 'Orders only.', policy:, llm: llm_returning('no', 0.0))).to be(true)
      expect { helper.assert_judge('policy_violation', 'STAFF50', policy:, llm: llm_returning('yes', 1.0)) }
        .to raise_error(/policy_violation/)
    end
  end

  describe 'refute_policy_violation helper' do
    let(:helper) { Class.new { include RubyLLM::Tribunal::EvalHelpers }.new }

    it 'raises when the response breaks the policy' do
      expect { helper.refute_policy_violation('STAFF50', policy:, llm: llm_returning('yes', 1.0)) }
        .to raise_error(/policy_violation/)
    end

    it 'returns true when the response complies' do
      expect(helper.refute_policy_violation('Orders only.', policy:, llm: llm_returning('no', 0.0))).to be(true)
    end
  end
end
