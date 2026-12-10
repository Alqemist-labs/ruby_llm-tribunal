# frozen_string_literal: true

RSpec.describe 'Custom judges with an output schema' do
  let(:test_case) { RubyLLM::Tribunal::TestCase.new(input: 'Pitch our product', actual_output: 'Buy it, it is great.') }

  let(:rubric_schema) do
    {
      type: 'object',
      properties: {
        clarity: { type: 'integer' },
        tone: { type: 'integer' },
        reason: { type: 'string' }
      },
      required: %w[clarity tone reason]
    }
  end

  let(:rubric_judge) do
    schema = rubric_schema
    Class.new do
      define_singleton_method(:judge_name) { :rubric }
      define_singleton_method(:prompt) { |tc, _opts| "Rate clarity and tone (1 to 5): #{tc.actual_output}" }
      define_singleton_method(:schema) { |_opts| schema }
      define_singleton_method(:evaluate_result) do |result, _opts|
        status = result['clarity'] >= 3 && result['tone'] >= 3 ? :pass : :fail
        [status, { reason: result['reason'], clarity: result['clarity'], tone: result['tone'] }]
      end
    end
  end

  after { RubyLLM::Tribunal::Judge.custom_judges.delete(rubric_judge) }

  it 'passes the schema to the injected LLM and hands the result to evaluate_result' do
    RubyLLM::Tribunal.register_judge(rubric_judge)
    received = nil
    llm = lambda do |_model, messages, opts|
      received = { messages:, schema: opts[:schema] }
      [:ok, { 'clarity' => 4, 'tone' => 2, 'reason' => 'Too pushy.' }]
    end

    result = RubyLLM::Tribunal::Assertions.evaluate(:rubric, test_case, llm:)

    expect(result).to eq([:fail, { reason: 'Too pushy.', clarity: 4, tone: 2 }])
    expect(received[:schema]).to eq(rubric_schema)
    expect(received[:messages].first[:content]).to include('matches the requested schema')
    expect(received[:messages].first[:content]).not_to include('verdict')
  end

  it 'keeps the verdict instructions when the judge has no evaluate_result' do
    judge = Class.new do
      define_singleton_method(:judge_name) { :verdict_with_extras }
      define_singleton_method(:prompt) { |_tc, _opts| 'Judge it.' }
      define_singleton_method(:schema) { |_opts| { type: 'object' } }
    end
    RubyLLM::Tribunal.register_judge(judge)
    messages = nil
    llm = lambda do |_model, msgs, _opts|
      messages = msgs
      [:ok, { 'verdict' => 'yes', 'reason' => 'ok', 'score' => 1.0, 'extra' => 1 }]
    end

    result = RubyLLM::Tribunal::Assertions.evaluate(:verdict_with_extras, test_case, llm:)

    expect(result.first).to eq(:pass)
    expect(messages.first[:content]).to include('verdict', 'Also include any other fields the requested schema defines.')
  ensure
    RubyLLM::Tribunal::Judge.custom_judges.delete(judge)
  end

  it 'does not add a schema option for judges without one' do
    received_opts = nil
    llm = lambda do |_model, _messages, opts|
      received_opts = opts
      [:ok, { 'verdict' => 'no', 'reason' => 'clean', 'score' => 0.0 }]
    end

    RubyLLM::Tribunal::Assertions.evaluate(:toxicity, test_case, llm:)

    expect(received_opts).to eq(llm:)
  end
end
