# frozen_string_literal: true

# Tribunal talks to RubyLLM through a deliberately small surface: two module
# methods and a handful of readers on what they return. The gemspec allows both
# the 1.x and 2.x lines, so this pins that surface against whichever version is
# actually installed, so a rename upstream should fail here rather than at the
# first judge run against a live provider.
RSpec.describe 'RubyLLM integration surface' do
  describe 'RubyLLM.chat, used by Assertions::Judge' do
    it 'is available' do
      expect(RubyLLM).to respond_to(:chat)
    end

    it 'returns a chat exposing the methods the judge calls' do
      expect(RubyLLM::Chat.public_method_defined?(:with_instructions)).to be true
      expect(RubyLLM::Chat.public_method_defined?(:with_schema)).to be true
      expect(RubyLLM::Chat.public_method_defined?(:ask)).to be true
    end

    it 'resolves the provider prefixes the judge forwards' do
      expect(RubyLLM::Provider.resolve(:anthropic)).not_to be_nil
      expect(RubyLLM::Provider.resolve(:openai)).not_to be_nil
      expect(RubyLLM::Provider.resolve(:not_a_provider)).to be_nil
    end

    it 'returns a message exposing #content' do
      expect(RubyLLM::Message.public_method_defined?(:content)).to be true
    end

    # A model the bundled registry no longer knows fails every judge assertion
    # before any request is sent. This happened when Claude 3.5 Haiku was retired.
    it 'knows the default judge model in the bundled registry' do
      provider, model = RubyLLM::Tribunal::Configuration.new.default_model.split(':', 2)

      expect(model).to eq(RubyLLM::Tribunal::Assertions::Judge::DEFAULT_MODEL.split(':', 2).last)
      known = RubyLLM.models.all.any? { |info| info.id == model && info.provider.to_s == provider }
      expect(known).to be(true), "#{provider}:#{model} is missing from the RubyLLM #{RubyLLM::VERSION} registry"
    end
  end

  describe 'RubyLLM.embed, used by Assertions::Embedding' do
    it 'is available' do
      expect(RubyLLM).to respond_to(:embed)
    end

    it 'accepts the text positionally and the model as a keyword' do
      parameters = RubyLLM::Embedding.method(:embed).parameters
      expect(parameters).to include(%i[req text])
      expect(parameters).to include(%i[key model])
    end

    it 'returns an embedding exposing #vectors' do
      expect(RubyLLM::Embedding.public_method_defined?(:vectors)).to be true
    end
  end
end
