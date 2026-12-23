---
name: agent-workflow
description: How an agent plans, fixes, commits, reviews and reports work in Gluon so changes land as clean designs instead of patches. Use when planning a feature or large change, fixing a bug or a review finding, writing a commit or pull request, writing a prompt for another agent, reviewing a delivery or deciding whether a change is done.
---

# Agent workflow

The rules for every contributor are in [AGENTS.md](../../../AGENTS.md) ("Rules for agents") and
[CONTRIBUTING.md](../../../CONTRIBUTING.md) ("Writing code", "Conventions", "Pull request checklist"). This skill is the
order in which an agent applies them.

## Before writing code

1. Read [docs/STATUS.md](../../../docs/STATUS.md) and the ADRs of the area ([docs/adr](../../../docs/adr/README.md)).
2. Work that adds a component, a module boundary or several hundred lines starts with a design: the public interface of
   each module (C headers, Swift types) and the data flow, reviewed before implementation. A changed decision is a new
   ADR (CONTRIBUTING.md, "Architecture Decision Records").
3. Measuring a binary, trying heuristics or probing Steam happens in a throwaway branch. Production code is written
   from the measurement, and the measurement and its method go to the doc that owns it (the spec for Steam facts).
4. Split a large change into steps that can be reviewed one by one.

## Fixing

- State the root cause and why the fix lives in the unit that owns the problem. A new flag, global, special case,
  magic number, retry or sleep that hides an ordering, layout or ownership problem is a patch: redesign the owner
  instead (CONTRIBUTING.md, "Fix the cause").
- Write the test first and watch it fail for the stated cause; when only Steam or a game can show the behavior, say so
  in the commit body and put the evidence in the pull request.
- Design corrections are best made by a fresh session that reads the code as a reviewer.
- An unavoidable shortcut goes to `docs/STATUS.md` with what removes it.

## Committing

- Subject and PR title rules: CONTRIBUTING.md, "Conventional Commits". Reuse a scope from `git log --format=%s -40`.
- Check a PR title before opening it:
  `GLUON_LINT_PR_TITLE='feat(x): y' GLUON_LINT_PR_NUMBER=<n> ./scripts/lint.sh --commits-only`.
- One commit per reviewable step; the code, its tests and the docs and skills it invalidates land together. Do not mix
  a refactor with a fix.
- Never merge pull requests or push to `main` (AGENTS.md).

## Prompting another agent

- Give the goal, the acceptance evidence and the rules (AGENTS.md); describe findings as symptom + evidence + the
  constraint the fix must respect, never as the patch to apply.
- Ask it to verify each finding before acting and to justify any it rejects; state the checks it must run and the
  state the machine (and Steam) must be left in.

## Reviewing a delivery

- Two passes on every delivery, fix rounds included: one for bugs and regressions, one for design (patches, layer
  violations, a fact stated in two places, docs or skills that no longer match the code).
- Review the diff of each fix round, not only the final state. Verify a reviewer's claim in the code before acting.

## Done means

- The checks in AGENTS.md ("Commands") pass; Steam evidence exists when the change touches Steam integration or
  rendering ([validation procedure](../steam-validation/references/validation.md#validating-through-steam)).
- `docs/STATUS.md` and every doc or skill the change touches match the code.
- The report lists what was verified with its evidence (test output, log or status lines, screenshots, FPS series) and
  what was not validated, with the reason.
