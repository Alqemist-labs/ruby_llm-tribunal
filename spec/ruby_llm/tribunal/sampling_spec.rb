# frozen_string_literal: true

RSpec.describe RubyLLM::Tribunal::Sampling do
  def attempt(status, failures: [], error: false, results: { contains: [status == :passed ? :pass : :fail, {}] })
    { input: 'Q', actual_output: 'A', status:, failures:, results:, duration_ms: 10, execution_error: error }
  end

  describe '.normalize_pass_rule' do
    it 'accepts rule names as symbols or strings' do
      expect(described_class.normalize_pass_rule(:majority)).to eq(:majority)
      expect(described_class.normalize_pass_rule('any')).to eq(:any)
    end

    it 'accepts a rate as a number or a string' do
      expect(described_class.normalize_pass_rule(0.8)).to eq(0.8)
      expect(described_class.normalize_pass_rule('0.75')).to eq(0.75)
      expect(described_class.normalize_pass_rule(1)).to eq(1.0)
    end

    it 'rejects anything else' do
      expect { described_class.normalize_pass_rule(:most) }.to raise_error(ArgumentError, /Unsupported pass rule/)
      expect { described_class.normalize_pass_rule(1.5) }.to raise_error(ArgumentError)
    end
  end

  describe '.passes?' do
    it 'applies each rule' do
      expect(described_class.passes?(3, 3, :all)).to be(true)
      expect(described_class.passes?(2, 3, :all)).to be(false)
      expect(described_class.passes?(1, 3, :any)).to be(true)
      expect(described_class.passes?(0, 3, :any)).to be(false)
      expect(described_class.passes?(2, 3, :majority)).to be(true)
      expect(described_class.passes?(2, 4, :majority)).to be(false)
      expect(described_class.passes?(4, 5, 0.8)).to be(true)
      expect(described_class.passes?(3, 5, 0.8)).to be(false)
    end
  end

  describe '.reduce' do
    let(:failing) { attempt(:failed, failures: [[:contains, 'Output missing']]) }

    it 'passes when the rule is met and reports the sample' do
      result = described_class.reduce([attempt(:passed), failing, attempt(:passed)], :majority)

      expect(result[:status]).to eq(:passed)
      expect(result[:failures]).to eq([])
      expect(result[:duration_ms]).to eq(30)
      expect(result[:attempts].length).to eq(3)
      expect(result[:sample]).to include(repeat: 3, pass_rule: :majority, passed: 2, failed: 1, errors: 0)
      expect(result[:sample][:assertions]).to eq(contains: { passed: 2, failed: 1, errors: 0, pass_rate: 2 / 3.0 })
    end

    it 'fails with the failures of every attempt, numbered' do
      result = described_class.reduce([failing, attempt(:passed), failing], :majority)

      expect(result[:status]).to eq(:failed)
      expect(result[:failures]).to eq([[:contains, 'Attempt 1: Output missing'], [:contains, 'Attempt 3: Output missing']])
    end

    it 'fails on any errored attempt whatever the rule' do
      errored = attempt(:failed, failures: [[:provider, 'error: timeout']], error: true, results: {})

      result = described_class.reduce([attempt(:passed), errored, attempt(:passed)], :any)

      expect(result).to include(status: :failed, execution_error: true)
      expect(result[:sample][:errors]).to eq(1)
    end
  end
end
