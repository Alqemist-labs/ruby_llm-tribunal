# frozen_string_literal: true

RSpec.describe RubyLLM::Tribunal::Assertions::Embedding do
  let(:test_case) do
    RubyLLM::Tribunal::TestCase.new(actual_output: 'The cat sleeps', expected_output: 'A cat is sleeping')
  end

  def stub_embeddings(first, second)
    allow(RubyLLM).to receive(:embed).and_return(
      instance_double(RubyLLM::Embedding, vectors: first),
      instance_double(RubyLLM::Embedding, vectors: second)
    )
  end

  describe '.evaluate with the default similarity' do
    it 'compares the flat vectors RubyLLM returns for a single text' do
      stub_embeddings([1.0, 0.0, 1.0], [1.0, 0.0, 1.0])

      result = described_class.evaluate(test_case, threshold: 0.9)

      expect(result.first).to eq(:pass)
      expect(result.last[:similarity]).to be_within(1e-9).of(1.0)
    end

    it 'also accepts a list holding one vector' do
      stub_embeddings([[1.0, 0.0]], [[0.0, 1.0]])

      result = described_class.evaluate(test_case, threshold: 0.5)

      expect(result.first).to eq(:fail)
      expect(result.last[:similarity]).to be_within(1e-9).of(0.0)
    end

    it 'passes the embedding model to RubyLLM' do
      stub_embeddings([1.0], [1.0])

      described_class.evaluate(test_case, embedding_model: 'text-embedding-3-large')

      expect(RubyLLM).to have_received(:embed).with('The cat sleeps', model: 'text-embedding-3-large')
    end

    it 'uses the configured embedding model by default' do
      stub_embeddings([1.0], [1.0])
      config = RubyLLM::Tribunal::Configuration.new
      config.embedding_model = 'text-embedding-3-large'
      allow(RubyLLM::Tribunal).to receive(:configuration).and_return(config)

      described_class.evaluate(test_case)

      expect(RubyLLM).to have_received(:embed).with('The cat sleeps', model: 'text-embedding-3-large')
    end

    it 'returns an error when RubyLLM raises' do
      allow(RubyLLM).to receive(:embed).and_raise(StandardError, 'boom')

      expect(described_class.evaluate(test_case)).to eq([:error, 'Failed to compute similarity: boom'])
    end
  end
end
