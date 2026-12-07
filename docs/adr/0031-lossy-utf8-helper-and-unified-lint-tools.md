# 0031 — LossyUTF8 helper and unified local/CI lint tools

- Status: Superseded by [0035](0035-steam-build-data-and-repository-checks.md)
- Date: 2026-12-07

## Context and Problem Statement

[ADR 0030](0030-lint-rule-conflicts-and-pinned-ci-tools.md) made two pragmatic choices that review identified as overly broad:

1. Disabling `optional_data_string_conversion` globally in `.swiftlint.yml` suppressed a useful rule across the entire Swift codebase just to preserve `ProcessRunner`'s intentional lossy UTF-8 decoding (`U+FFFD` replacement).
2. `scripts/lint.sh` only used `build/lint-tools/bin` when already present and otherwise fell back to Homebrew LLVM (`23.1.7`), diverging from the pinned LLVM (`23.1.5`) used in CI, while `scripts/fetch-lint-tools.sh` extracted the entire 2.0 GB LLVM `lib/` directory even though `clang-tidy` only needs `lib/clang/23/include` (16 MB).

## Considered Options

- **Option 1: Keep `optional_data_string_conversion` disabled globally and keep Homebrew fallback in `lint.sh`.**
- **Option 2: Own lossy UTF-8 decoding in `LossyUTF8` (re-enabling `optional_data_string_conversion`), and unify local and CI lint runs on the slimmed SHA-256-pinned toolchain.**

## Decision Outcome

Chosen option: "Option 2", amending [ADR 0030](0030-lint-rule-conflicts-and-pinned-ci-tools.md):

1. **Re-enable `optional_data_string_conversion` in `.swiftlint.yml`:** Extract `GluonCore/System/LossyUTF8.swift` using `Unicode.UTF8` directly so `ProcessRunner` preserves invalid bytes as `U+FFFD` with one dedicated owner and zero SwiftLint exclusions or suppressions.
2. **Run the same pinned lint tools locally and in CI:** `scripts/lint.sh` fetches and uses `build/lint-tools` via `scripts/fetch-lint-tools.sh` instead of falling back to Homebrew LLVM, and `fetch-lint-tools.sh` extracts only `bin/clang-tidy` and `lib/clang/<major>/include` from the LLVM archive.

### Consequences

- Good: `optional_data_string_conversion` remains enforced everywhere in Swift; local and CI lint runs execute identical SHA-256-verified tool versions; CI cache size drops from ~2.2 GB to ~210 MB.
- Bad: First local `./scripts/lint.sh` run downloads the pinned lint tools (~210 MB extracted) if `build/lint-tools` is absent.

## More Information

- `.swiftlint.yml`, `components/app/Sources/GluonCore/System/LossyUTF8.swift`, `scripts/lint.sh`, `scripts/fetch-lint-tools.sh`.
- Amends [ADR 0030](0030-lint-rule-conflicts-and-pinned-ci-tools.md).
