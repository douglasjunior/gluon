---
name: skill-authoring
description: The standard for Gluon's agent skills in .agents/skills - when a skill is worth having, the frontmatter, what the body may contain, size, references, and keeping skills from restating the docs. Use when creating, editing, reviewing, merging or deleting any SKILL.md, or when a code or doc change makes a skill wrong.
---

# Skill authoring

Skills live in `.agents/skills/<name>/SKILL.md` (`.claude/skills` links to that folder). Only the `name` and
`description` of every skill are always in an agent's context; the body is loaded when the description matches the
task. A skill exists to give an agent what the docs do not: when to act, the steps in order, the pitfalls that bit
agents before, and where the facts are. Its `references/` hold the
facts themselves when only agents need them; `docs/` is for people
([ADR 0078](../../../docs/adr/0078-agent-references-live-in-skills.md)).

## A skill is worth having when

- a task needs a procedure or pitfalls that are not written in the owning doc, and
- the task is narrow enough that the text is not needed in every session (rules for every task go in `AGENTS.md`).

A skill that would only say "read doc X" is not a skill; add the pointer to the AGENTS.md skills index or the doc
itself instead.

## Frontmatter

- `name`: lowercase `a-z0-9-`, identical to the folder name.
- `description`: what the skill covers, then "Use when ..." with the concrete tasks, files and symptoms that should
  load it. At most 1024 characters; aim for 300 to 500. No other fields.

## Body

- Start with one line naming the owning docs or references (with section names) for the area.
- Then the procedure steps in order, the rules or pitfalls a competent contributor would still get wrong, and pointers.
- **Never restate a fact a doc, a reference or the code owns**: a list of files, flags, variables, limits, features, defaults,
  commands with their options. Point to the doc section or the file that defines it. One place per fact
  (CONTRIBUTING.md) applies to skills.
- Name code by path and symbol so an agent can open it; do not paraphrase what a header comment already says.
- Every statement must be true of the current code. Do not write a fact you have not checked in the repository.
- English, 120-column wrap, current state only, no history ("now", "no longer", "was").
- Aim for under about 80 lines in `SKILL.md`.
- Do not reference another skill by name; describe the concept so the other skill's description matches. A fact another
  skill's reference owns is linked by its path.

## References

- A `references/` file owns facts that work on the area needs and no doc states. It is loaded only when the body or
  another file sends the agent to it, so say there what it holds.
- Split by task, so an agent loads only the part it needs; do not split one procedure over two files.
- A fact people need too stays in `docs/`; the skill links to it.

## Keeping skills true

- A change that invalidates a skill updates it in the same commit, as for a doc.
- Review a skill change against the code: every path, symbol, command and flag it names must exist.
- When a skill is added, renamed or removed, update the skills index in `AGENTS.md`.
