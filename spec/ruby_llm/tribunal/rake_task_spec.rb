# frozen_string_literal: true

require 'open3'

# Runs `rake tribunal:eval` in a subprocess to check the exit status CI sees.
RSpec.describe 'rake tribunal:eval' do
  def run_eval(cases, *options)
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'cases.json')
      File.write(path, JSON.generate(cases))
      _out, status = Open3.capture2e('bundle', 'exec', 'rake', "tribunal:eval[#{path}]", *options,
                                     chdir: File.expand_path('../../..', __dir__))
      status.exitstatus
    end
  end

  let(:passing) { { input: 'Q', actual_output: 'Within 30 days.', expected: { contains: '30 days' } } }
  let(:failing) { { input: 'Q', actual_output: 'No idea.', expected: { contains: '30 days' } } }

  it 'exits 0 when every case passes' do
    expect(run_eval([passing])).to eq(0)
  end

  it 'keeps quality failures report-only without a threshold' do
    expect(run_eval([passing, failing])).to eq(0)
  end

  it 'exits 1 below the threshold' do
    expect(run_eval([passing, failing], '--threshold=0.8')).to eq(1)
  end

  it 'exits 1 when an assertion errors' do
    errored = { input: 'Q', actual_output: 'A', expected: { faithful: {} } }

    expect(run_eval([errored])).to eq(1)
  end
end
