# frozen_string_literal: true

module RubyLLM
  module Tribunal
    # Configuration for Tribunal.
    #
    # @example
    #   RubyLLM::Tribunal.configure do |config|
    #     config.default_model = "anthropic:claude-haiku-4-5"
    #     config.default_threshold = 0.8
    #     config.verbose = true
    #   end
    class Configuration
      # Default LLM model for judge assertions
      # @return [String]
      attr_accessor :default_model

      # Default threshold for judge assertions (0.0-1.0)
      # @return [Float]
      attr_accessor :default_threshold

      # Whether to print verbose output
      # @return [Boolean]
      attr_accessor :verbose

      # Custom judges to register
      # @return [Array<Class>]
      attr_accessor :custom_judges

      # Default embedding model for the similar assertion
      # @return [String]
      attr_accessor :embedding_model

      # Ask the judge model for structured output (RubyLLM with_schema)
      # instead of parsing JSON from its text. Off by default because not
      # every model supports it.
      # @return [Boolean]
      attr_accessor :structured_output

      def initialize
        @default_model = 'anthropic:claude-haiku-4-5'
        @default_threshold = 0.8
        @verbose = false
        @custom_judges = []
        @structured_output = false
        @embedding_model = 'text-embedding-3-small'
      end
    end
  end
end
