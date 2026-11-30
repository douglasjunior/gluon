# 0016 — Interactive CLI setup wizard (`gluon-cli`)

- Status: Superseded by [0017](0017-swiftui-setup-app-distributed-as-dmg.md)
- Date: 2026-11-29

## Context and Problem Statement

Getting from a checkout to games running needs several steps (build, import GPTK, install the enabler, register the tool).
Milestone M6 asked for a guided setup, either a friendly CLI or a native GUI.

## Considered Options

- An interactive command line tool.
- A native macOS GUI.

## Decision Outcome

Chosen option: "An interactive CLI" (`gluon-cli` with `setup`, `status`, `build`, `smoke`, `import-gptk`, `install-steam`),
the quickest way to automate the sequence for developers.

### Consequences

- Good: simple and scriptable.
- Bad: it still required a source build, a terminal and developer tools, so it did not serve people who only want to play.

## More Information

Replaced by the GUI app: [0017](0017-swiftui-setup-app-distributed-as-dmg.md). `gluon-cli` was removed. Commit `d4ae94c`.
