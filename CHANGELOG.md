# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.2.0] - 2026-12-10

### Changed

- **RubyLLM 2.x support.** The dependency is now `ruby_llm >= 1.9, < 3` (was `~> 1.0`). RubyLLM 1.9 is the first release whose bundled registry knows Claude Haiku 4.5. Thanks to @NielsKSchjoedt for the 2.0 work (#3).
- **Default judge model is `anthropic:claude-haiku-4-5`.** Anthropic retired Claude 3.5 Haiku on 2026-02-19, so every judge assertion failed with the previous default.
- **`rake tribunal:eval` fails on errors.** A judge error or a provider exception used to leave the case marked as passed and the task exited 0. Such a case is now failed, its error is listed with the failures, and the task exits 1 whatever the threshold. The summary gains an `errors` count.
- The `similar` assertion no longer requires the `neighbor` gem, which it never used.
- A provider prefix in the model string (`anthropic:`, `openai:`, ...) is passed to RubyLLM when RubyLLM knows it. Unknown prefixes are still ignored.

### Fixed

- `similar` compared two floats instead of two vectors and always returned an error, unless a custom `similarity_fn` was given.
- Dataset assertions written as a list (`[type, options]` pairs or bare names) were flattened and made the evaluation raise.
- Datasets accept assertions under `assertions`, as the README showed, as well as under `expected`.
- `assert_judge` and `config.embedding_model`, shown in the README, now exist.

### Added

Several of these come from [Tribunal for Elixir](https://github.com/georgeguimaraes/tribunal) 2.x and 3.x.

- **Repeated sampling**: `RubyLLM::Tribunal.sample`, the `assert_eval` helper, and `--repeat` / `--pass-rule` for the rake task. Pass rules: `:all`, `:any`, `:majority` or a minimum rate. An error in any attempt fails the case.
- **`policy_violation` judge** and `refute_policy_violation` helper, to grade a response against a policy you write.
- **Group gates**: `--group-by=field` reports pass rates per metadata value, `--group-threshold` requires a rate in every group. A case without the field stops the run before any provider or judge call.
- `--limit` and `--offset` to run a slice of the dataset.
- **Custom judge schemas**: a judge can define `schema(opts)` to get structured fields beyond verdict, reason and score, and `validate_options(opts)` to check its options.
- `structured_output` option (per assertion or in the configuration, off by default) to ask judges for a JSON schema with RubyLLM's `with_schema`.
- `assume_model_exists: true` for judge models missing from the RubyLLM registry.
- `RubyLLM::Tribunal::Runner` runs datasets from Ruby, the engine behind `rake tribunal:eval`.
- Case results include `actual_output`, `execution_error` and `metadata`. Failed cases show the evaluated output in console, text, HTML and JUnit reports.
- CI runs Ruby 3.2 to 3.4 against RubyLLM 1.9 and the latest 2.x.

## [0.1.1] - 2026-01-16

### Fixed

- **Critical**: Fixed incorrect threshold logic for negative metrics (toxicity, hallucination, bias, etc.) with `partial` verdicts. High scores on negative metrics now correctly result in failures.
- **Concurrency**: The `--concurrency` option now gracefully falls back to sequential execution when the `parallel` gem is not installed, with a helpful warning message.

### Added

- Tests for negative metric edge cases (partial verdicts with inverted threshold logic)

## [0.1.0] - 2026-01-15

### Added

- Initial release of RubyLLM::Tribunal
- **Deterministic assertions**: `contains`, `regex`, `json`, `equals`, `starts_with`, `ends_with`, `min_length`, `max_length`, `word_count`, `max_tokens`, `url`, `email`, `levenshtein`
- **LLM-as-Judge assertions**: `faithful`, `relevant`, `correctness`, `refusal`, `hallucination`, `bias`, `toxicity`, `harmful`, `jailbreak`, `pii`
- **Embedding-based assertions**: `similar` (requires `neighbor` gem)
- **Red Team attack generation**: encoding attacks, injection attacks, jailbreak attacks
- **Multiple reporters**: console, text, JSON, HTML, GitHub Actions, JUnit XML
- **Test framework integration**: RSpec and Minitest helpers via `EvalHelpers` module
- **Dataset-driven evaluations**: JSON and YAML dataset support
- **Rake tasks**: `tribunal:init` and `tribunal:eval`
- **Custom judges**: Register your own evaluation criteria
- **Configuration**: Customizable models, thresholds, and verbosity

### Dependencies

- Requires Ruby >= 3.2
- Requires `ruby_llm` >= 1.0
- Optional: `neighbor` gem for embedding-based similarity

[Unreleased]: https://github.com/Alqemist-labs/ruby_llm-tribunal/compare/v0.1.1...HEAD
[0.1.1]: https://github.com/Alqemist-labs/ruby_llm-tribunal/compare/v0.1.0...v0.1.1
[0.1.0]: https://github.com/Alqemist-labs/ruby_llm-tribunal/releases/tag/v0.1.0
