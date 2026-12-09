# frozen_string_literal: true

module RubyLLM
  module Tribunal
    # Parses the --name=value options of `rake tribunal:eval`.
    module CLIOptions
      PARSERS = {
        'format' => :itself.to_proc,
        'output' => :itself.to_proc,
        'provider' => :itself.to_proc,
        'threshold' => :to_f.to_proc,
        'concurrency' => :to_i.to_proc,
        'files' => ->(value) { value.split(',') },
        'repeat' => ->(value) { Integer(value) },
        'pass-rule' => ->(value) { Sampling.normalize_pass_rule(value) }
      }.freeze

      # @param argv [Array<String>]
      # @return [Hash] Options keyed by symbol (pass-rule becomes :pass_rule)
      def self.parse(argv)
        argv.each_with_object({}) do |arg, options|
          next options[:strict] = true if arg == '--strict'

          name, value = arg.match(/\A--([a-z-]+)=(.+)\z/)&.captures
          options[name.tr('-', '_').to_sym] = PARSERS[name].call(value) if PARSERS.key?(name)
        end
      end
    end
  end
end
