# 0030 — Lint rule conflicts and pinned CI tools

- Status: Superseded by [0035](0035-steam-build-data-and-repository-checks.md)
- Date: 2026-12-07

## Context and Problem Statement

Hardening the repository's lint and CI guardrails ([ADR 0029](0029-steam-integration-hardening-and-guardrails.md)) surfaced three places where a linter rule or CI setup conflicted with correct behavior or reproducibility:

1. SwiftLint's `optional_data_string_conversion` warns on `String(decoding: data, as: UTF8.self)` and suggests `String(bytes: data, encoding: .utf8)`. Replacing lossy decoding with `String(bytes:encoding: .utf8) ?? ""` in `ProcessRunner` caused a single invalid UTF-8 byte in `codesign`/`ditto`/`hdiutil` output to turn an entire streamed line or captured process output into `""`.
2. `shellcheck` on `scripts/lib/*.sh` in isolation emits `SC2034` ("appears unused") for library-exported variables and arrays (`LOGS_DIR`, `GLUON_RUNTIME_COMPONENTS`, `ENABLER_PURE_SOURCES`, `ENABLER_RUNTIME_SOURCES`) that are only referenced by scripts that source the library.
3. Installing `llvm`, `shellcheck`, and `swiftlint` in CI via unpinned `brew install` allows upstream Homebrew formula bumps to break CI builds before the post-install version grep runs.

## Considered Options

- **Option 1: Change code or add per-line suppressions (`// swiftlint:disable:next`, `# shellcheck disable=`), and keep `brew install` in CI.**
- **Option 2: Resolve rule conflicts at the rule/config level with documented reasoning, and pin CI lint tools by release archive + SHA-256.**

## Decision Outcome

Chosen option: "Option 2", because runtime correctness and reproducibility take precedence over satisfying a linter's default heuristics:

1. **Disable `optional_data_string_conversion` in `.swiftlint.yml`:** `ProcessRunner` intentionally uses lossy `String(decoding: ..., as: UTF8.self)` so invalid bytes become `U+FFFD` without discarding surrounding tool output. Disabling the rule globally in `.swiftlint.yml` avoids per-line suppressions while preserving correct lossy decoding.
2. **Run `shellcheck -x -P SCRIPTDIR -e SC2034` on `scripts/lib/*.sh`:** `scripts/lint.sh` checks all library files under `scripts/lib/*.sh` with `-e SC2034` (since exported library variables are consumed by callers, not inside the library file itself), while keeping `SC2034` enabled for all executable scripts (`scripts/*.sh`, `components/app/build-app.sh`).
3. **Pin CI lint tools via SHA-256-verified release downloads:** `scripts/fetch-lint-tools.sh` downloads exact pinned versions of LLVM (`clang-tidy`), `shellcheck`, and `swiftlint`, verifies each archive's SHA-256 digest, and caches them in `.github/workflows/ci.yml` alongside SHA-pinned GitHub Actions.

### Consequences

- Good: `ProcessRunner` preserves all valid output around invalid UTF-8 bytes, `scripts/lib/*.sh` is linted by `shellcheck`, and CI lint runs are immune to Homebrew formula drift.
- Bad: Tool versions in `scripts/fetch-lint-tools.sh` must be bumped deliberately when upgrading `clang-tidy`, `shellcheck`, or `swiftlint`.

## More Information

- `.swiftlint.yml`, `scripts/lint.sh`, `scripts/fetch-lint-tools.sh`, `.github/workflows/ci.yml`.
- [ADR 0029](0029-steam-integration-hardening-and-guardrails.md).
