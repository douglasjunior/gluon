# 0035 — Steam build data in anchor files, and what the repository checks enforce

- Status: Accepted
- Date: 2026-12-07

## Context and Problem Statement

ADRs 0029, 0030, 0031 and 0034 mixed a few lasting decisions about the Steam integration and the repository checks with
implementation details that belong in the code and in git history. This ADR keeps the decisions and supersedes the
four.

## Considered Options

- Keep one ADR per review round.
- Keep only the decisions, in one ADR, and let the code, the spec and git history carry the rest.

## Decision Outcome

Chosen option: "Keep only the decisions, in one ADR".

1. **Everything that depends on the Steam build lives in `components/enabler/anchors/<build>.json`**, never in C code
   (amends [0028](0028-own-enabler.md)). Every key is required and range-checked when the file loads. Without a valid
   file for the running build, the hooks into `steamclient.dylib` and the `steamui` patching refuse to install and
   report it; only `spawn_filter` runs. A new Steam build needs a new file:
   [ANCHOR-MAINTENANCE.md](../ANCHOR-MAINTENANCE.md).
2. **The status file is appended, not reset on each Steam start**, and truncated only past a size limit, so that
   reports from a game still running across a Steam restart survive; readers take the state after the latest Steam
   start (amends [0028](0028-own-enabler.md)).
   The `steamui` patching knows which scripts hold its anchors (`webpatch.files` in the anchor file): it reports
   `ok` once every anchor is patched, `failed` once every listed script was opened without that, and `pending` until
   then, which is also the outcome when Steam serves its UI from the cache and never opens the scripts. No timer or
   directory scan decides a failure.
3. **The `lsteamclient` series has one behavior per patch**, documented in
   `patches/lsteamclient/README.md` (amends [0026](0026-own-lsteamclient-patches.md)).
4. **`scripts/runtime-hash.sh` alone lists the runtime inputs.** The runtime workflow runs on every push to `main` and
   does nothing when the runtime for the current hash exists, so no second list has to be kept in sync (amends
   [0021](0021-content-addressed-prebuilt-runtime.md)).
5. **Linters are pinned and identical locally and in CI.** `scripts/fetch-lint-tools.sh` downloads exact releases of
   `clang-tidy`, `shellcheck` and `swiftlint` and verifies their SHA-256; `scripts/lint.sh` uses them in both places.
6. **A check is kept only if it catches a real, recurring class of defect** that review would otherwise miss. When a
   linter's rule conflicts with correct code, the code stays correct and the conflict is resolved with a local,
   justified suppression, not by rewriting the code to satisfy the rule or by repository-specific `grep` rules.

### Consequences

- Good: a Steam update is handled by adding a data file and running the checks in
  [ANCHOR-MAINTENANCE.md](../ANCHOR-MAINTENANCE.md), without C changes.
- Good: the repository checks are few, and each failure points at a real problem.
- Bad: rules that are not checked automatically (layering, naming) depend on review and on the structure of the code.

## More Information

Supersedes [0029](0029-steam-integration-hardening-and-guardrails.md),
[0030](0030-lint-rule-conflicts-and-pinned-ci-tools.md), [0031](0031-lossy-utf8-helper-and-unified-lint-tools.md) and
[0034](0034-steam-integration-updates-and-amendments.md). Amends [0021](0021-content-addressed-prebuilt-runtime.md),
[0026](0026-own-lsteamclient-patches.md) and [0028](0028-own-enabler.md).
