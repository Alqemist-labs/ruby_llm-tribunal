# frozen_string_literal: true

# Covers the path that calls RubyLLM (no opts[:llm] injection).
RSpec.describe RubyLLM::Tribunal::Assertions::Judge do
  let(:test_case) do
    RubyLLM::Tribunal::TestCase.new(input: 'Return policy?', actual_output: 'Within 30 days.', context: ['30 days.'])
  end
  let(:verdict) { { 'verdict' => 'yes', 'reason' => 'Grounded.', 'score' => 1.0 } }
  let(:chat) { double('chat') }

  def stub_chat(response)
    allow(chat).to receive_messages(with_instructions: chat, with_schema: chat, ask: response)
    allow(RubyLLM).to receive(:chat).and_return(chat)
  end

  describe 'model string' do
    before { stub_chat(double('message', content: verdict.to_json)) }

    it 'passes a provider prefix RubyLLM knows' do
      described_class.evaluate(:faithful, test_case, model: 'anthropic:claude-haiku-4-5')

      expect(RubyLLM).to have_received(:chat).with(model: 'claude-haiku-4-5', provider: :anthropic)
    end

    it 'drops a prefix RubyLLM does not know, as before' do
      described_class.evaluate(:faithful, test_case, model: 'google:gemini-2.5-flash')

      expect(RubyLLM).to have_received(:chat).with(model: 'gemini-2.5-flash')
    end

    it 'accepts a model without prefix' do
      described_class.evaluate(:faithful, test_case, model: 'gpt-4.1-mini')

      expect(RubyLLM).to have_received(:chat).with(model: 'gpt-4.1-mini')
    end

    it 'forwards assume_model_exists with a known provider' do
      described_class.evaluate(:faithful, test_case, model: 'openai:my-finetune', assume_model_exists: true)

      expect(RubyLLM).to have_received(:chat).with(model: 'my-finetune', provider: :openai, assume_model_exists: true)
    end
  end

  describe 'text output' do
    it 'parses the JSON verdict without asking for a schema' do
      stub_chat(double('message', content: "Here you go: #{verdict.to_json}"))

      result = described_class.evaluate(:faithful, test_case, {})

      expect(result.first).to eq(:pass)
      expect(chat).not_to have_received(:with_schema)
    end
  end

  describe 'structured output' do
    it 'sends the verdict schema and parses the JSON content (RubyLLM 2)' do
      stub_chat(double('message', content: verdict.to_json, parsed: verdict))

      result = described_class.evaluate(:faithful, test_case, structured_output: true)

      expect(chat).to have_received(:with_schema).with(described_class::VERDICT_SCHEMA)
      expect(result).to eq([:pass, { verdict: 'yes', reason: 'Grounded.', score: 1.0 }])
    end

    it 'reads a Hash from #content (RubyLLM 1.x)' do
      stub_chat(double('message', content: verdict))

      result = described_class.evaluate(:faithful, test_case, structured_output: true)

      expect(result.first).to eq(:pass)
    end

    it 'can be enabled in the configuration' do
      stub_chat(double('message', content: verdict))
      config = RubyLLM::Tribunal::Configuration.new
      config.structured_output = true
      allow(RubyLLM::Tribunal).to receive(:configuration).and_return(config)

      described_class.evaluate(:faithful, test_case, {})

      expect(chat).to have_received(:with_schema)
    end
  end

  describe 'with a real RubyLLM chat and a stubbed HTTP response' do
    around do |example|
      previous = RubyLLM.config.anthropic_api_key
      RubyLLM.config.anthropic_api_key = 'test-key'
      example.run
    ensure
      RubyLLM.config.anthropic_api_key = previous
    end

    let(:anthropic_request) do
      body = {
        id: 'msg_1', type: 'message', role: 'assistant', model: 'claude-haiku-4-5',
        content: [{ type: 'text', text: verdict.to_json }],
        stop_reason: 'end_turn', usage: { input_tokens: 10, output_tokens: 5 }
      }
      # RubyLLM 2 resolves the alias to the dated id before sending it.
      stub_request(:post, 'https://api.anthropic.com/v1/messages')
        .with { |req| JSON.parse(req.body)['model'].start_with?('claude-haiku-4-5') }
        .to_return(status: 200, body: body.to_json, headers: { 'Content-Type' => 'application/json' })
    end

    it 'sends the request to Anthropic with the default judge model' do
      request = anthropic_request

      result = described_class.evaluate(:faithful, test_case, {})

      expect(request).to have_been_requested
      expect(result.first).to eq(:pass)
    end

    it 'reads the verdict with structured output enabled' do
      request = anthropic_request

      result = described_class.evaluate(:faithful, test_case, structured_output: true)

      expect(request).to have_been_requested
      expect(result.first).to eq(:pass)
    end
  end
end
