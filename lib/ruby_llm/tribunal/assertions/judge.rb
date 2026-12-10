# frozen_string_literal: true

module RubyLLM
  module Tribunal
    module Assertions
      # LLM-as-judge assertions for evaluating LLM outputs.
      #
      # Uses RubyLLM to get structured verdicts from the judge model.
      module Judge
        DEFAULT_MODEL = 'anthropic:claude-haiku-4-5'
        DEFAULT_THRESHOLD = 0.8

        VERDICT_FORMAT = <<~TEXT
          Always respond with valid JSON containing:
          - verdict: "yes", "no", or "partial"
          - reason: A brief explanation
          - score: A float from 0.0 to 1.0
        TEXT
        CLOSING = 'Be objective and consistent in your evaluations.'
        private_constant :VERDICT_FORMAT, :CLOSING

        SYSTEM_PROMPT = <<~PROMPT.freeze
          You are a precise evaluator of LLM outputs. Your task is to assess outputs
          based on specific criteria and provide structured verdicts.

          #{VERDICT_FORMAT}
          #{CLOSING}
        PROMPT

        # JSON schema sent to the model when structured output is enabled.
        VERDICT_SCHEMA = {
          type: 'object',
          properties: {
            verdict: { type: 'string', enum: %w[yes no partial] },
            reason: { type: 'string' },
            score: { type: 'number' }
          },
          required: %w[verdict reason score],
          additionalProperties: false
        }.freeze

        class << self
          # Returns list of available judge assertion types.
          #
          # @return [Array<Symbol>]
          def available
            Tribunal::Judge.all_judge_names
          end

          # Evaluates a judge assertion against a test case.
          #
          # @param type [Symbol] The judge type
          # @param test_case [TestCase] The test case
          # @param opts [Hash] Options
          # @return [Array] [:pass, details], [:fail, details], or [:error, message]
          def evaluate(type, test_case, opts)
            judge_class = Tribunal::Judge.find(type)
            return [:error, "Unknown judge assertion: #{type}"] unless judge_class

            # Validate test case and options
            error = judge_class.validate(test_case) if judge_class.respond_to?(:validate)
            error ||= judge_class.validate_options(opts) if judge_class.respond_to?(:validate_options)
            return [:error, error] if error

            run_judge(judge_class, test_case, opts)
          end

          private

          def run_judge(judge_class, test_case, opts)
            model = opts[:model] || Tribunal.configuration.default_model || DEFAULT_MODEL
            threshold = opts[:threshold] || Tribunal.configuration.default_threshold || DEFAULT_THRESHOLD
            prompt = judge_class.prompt(test_case, opts)

            response = call_llm(model, prompt, opts, judge_class)

            case response
            in [:ok, result]
              # Check if judge has custom evaluation
              if judge_class.respond_to?(:evaluate_result)
                custom_result = judge_class.evaluate_result(result, opts)
                return custom_result if custom_result
              end

              negative_metric = judge_class.respond_to?(:negative_metric?) && judge_class.negative_metric?
              interpret_response(result, threshold, negative_metric)
            in [:error, reason]
              [:error, reason.to_s]
            end
          end

          def call_llm(model, prompt, opts, judge_class)
            schema = schema_for(judge_class, opts)
            instructions = system_prompt(judge_class, schema)

            # Allow injecting custom LLM for tests via opts[:llm]
            if opts[:llm]
              llm_opts = schema ? opts.merge(schema:) : opts
              return opts[:llm].call(model, build_messages(prompt, instructions), llm_opts)
            end

            call_ruby_llm(model, prompt, opts, instructions, schema)
          end

          def build_messages(prompt, instructions)
            [
              { role: 'system', content: instructions },
              { role: 'user', content: prompt }
            ]
          end

          # A judge class may declare its own output schema with .schema(opts).
          # Built-in judges use VERDICT_SCHEMA when structured output is enabled.
          def schema_for(judge_class, opts)
            custom = judge_class.schema(opts) if judge_class.respond_to?(:schema)
            return custom if custom

            structured = opts.fetch(:structured_output) { Tribunal.configuration.structured_output }
            VERDICT_SCHEMA if structured
          end

          def system_prompt(judge_class, schema)
            return SYSTEM_PROMPT if schema.nil? || schema.equal?(VERDICT_SCHEMA)

            format = if judge_class.respond_to?(:evaluate_result)
                       "Always respond with valid JSON that matches the requested schema.\n"
                     else
                       "#{VERDICT_FORMAT}Also include any other fields the requested schema defines.\n"
                     end

            <<~PROMPT
              You are a precise evaluator of LLM outputs. Your task is to assess outputs
              based on specific criteria.

              #{format}
              #{CLOSING}
            PROMPT
          end

          def call_ruby_llm(model, prompt, opts, instructions, schema)
            chat = RubyLLM.chat(**chat_options(model, opts))
            chat.with_instructions(instructions)
            chat.with_schema(schema) if schema

            # With a schema, RubyLLM 1.x returns a Hash in #content and 2.x the
            # JSON text. Providers that ignore the schema return plain text.
            parse_judge_response(chat.ask(prompt).content)
          rescue StandardError => e
            [:error, e.message]
          end

          def parse_judge_response(content)
            return [:ok, content] if content.is_a?(Hash)

            text = content.to_s
            return [:error, 'Judge model returned an empty response'] if text.strip.empty?

            parsed = parse_json_object(text)
            parsed ? [:ok, parsed] : [:error, "Failed to parse LLM response as JSON: #{text[0, 200]}"]
          end

          # Parses the whole text, then the first {...} block in it.
          def parse_json_object(text)
            [text, text[/\{[\s\S]*\}/]].compact.each do |candidate|
              parsed = JSON.parse(candidate)
              return parsed if parsed.is_a?(Hash)
            rescue JSON::ParserError
              next
            end
            nil
          end

          def parse_model(model_string)
            if model_string.include?(':')
              model_string.split(':', 2)
            else
              [nil, model_string]
            end
          end

          # Builds the RubyLLM.chat arguments from a "provider:model" string.
          # The prefix is passed as provider: only when RubyLLM knows it, so
          # prefixes that were ignored before (like "google:") keep working.
          def chat_options(model, opts)
            provider, model_name = parse_model(model)
            options = { model: model_name }
            options[:provider] = provider.to_sym if provider && RubyLLM::Provider.resolve(provider)
            options[:assume_model_exists] = true if opts[:assume_model_exists] && options[:provider]
            options
          end

          def interpret_response(response, threshold, negative_metric)
            details = {
              verdict: response['verdict'],
              reason: response['reason'],
              score: response['score']
            }

            verdict_result(response['verdict'], response['score'], threshold, negative_metric, details)
          end

          def verdict_result(verdict, score, threshold, negative_metric, details)
            return [:error, "Unexpected verdict: #{verdict}"] unless %w[yes no partial].include?(verdict)

            passed = case verdict
                     when 'yes' then !negative_metric
                     when 'no' then negative_metric
                     when 'partial'
                       return [:fail, details] unless score.is_a?(Numeric)

                       # For negative metrics (toxicity, hallucination, etc.), high score = bad
                       # So we invert the comparison: pass if score is LOW enough
                       negative_metric ? score <= (1.0 - threshold) : score >= threshold
                     end

            passed ? [:pass, details] : [:fail, details]
          end
        end
      end
    end
  end
end
