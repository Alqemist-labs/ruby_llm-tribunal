# frozen_string_literal: true

RSpec.describe RubyLLM::Tribunal::CLIOptions do
  it 'parses the options of rake tribunal:eval' do
    argv = %w[tribunal:eval -- --format=json --output=out.json --provider=MyApp::RAG:query --threshold=0.8
              --strict --concurrency=4 --files=a.yaml,b.json --repeat=5 --pass-rule=majority]

    expect(described_class.parse(argv)).to eq(
      format: 'json', output: 'out.json', provider: 'MyApp::RAG:query', threshold: 0.8, strict: true,
      concurrency: 4, files: %w[a.yaml b.json], repeat: 5, pass_rule: :majority
    )
  end

  it 'parses limit, offset and group gates' do
    argv = %w[--limit=10 --offset=20 --group-by=category --group-threshold=0.9]

    expect(described_class.parse(argv)).to eq(limit: 10, offset: 20, group_by: 'category', group_threshold: 0.9)
  end

  it 'accepts a rate as pass rule' do
    expect(described_class.parse(['--pass-rule=0.6'])).to eq(pass_rule: 0.6)
  end

  it 'ignores unknown options' do
    expect(described_class.parse(['--verbose', '--color=auto'])).to eq({})
  end

  it 'rejects an invalid repeat or pass rule' do
    expect { described_class.parse(['--repeat=many']) }.to raise_error(ArgumentError)
    expect { described_class.parse(['--pass-rule=most']) }.to raise_error(ArgumentError)
  end
end
