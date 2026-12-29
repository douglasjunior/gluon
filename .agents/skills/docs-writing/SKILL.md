---
name: docs-writing
description: Where each kind of fact is documented in Gluon and how to edit docs without stating a fact twice - the owning doc per topic, current state instead of history, ADR changes, STATUS.md updates and measured claims. Use when creating or editing README, AGENTS.md, CONTRIBUTING.md, anything in docs/, a skill reference, an ADR, docs/STATUS.md, a patch README or user-facing text.
---

# Docs writing

Conventions (English, 120-column wrap, README.pt-BR.md in the same change, ADR procedure) are in
[CONTRIBUTING.md](../../../CONTRIBUTING.md) ("Conventions", "Architecture Decision Records"). One place per fact
(CONTRIBUTING.md, "Writing code") applies to docs too: link to the owner instead of repeating it.

## Which doc owns what

`docs/` is for people: users, contributors and the maintainer. What an agent needs in context to work on one area lives
in that area's skill, under `references/` ([ADR 0078](../../../docs/adr/0078-agent-references-live-in-skills.md)).

| Fact | Owner |
|---|---|
| Rules for agents, the check commands | `AGENTS.md` |
| Contribution and code rules, PR checklist, quirks, localization | `CONTRIBUTING.md` |
| Current state, known issues, backlog, open decisions, user actions | `docs/STATUS.md` |
| Game and prefix diagnoses | `game-compatibility/references/` |
| Components, flow, layers, backends, variants | `docs/ARCHITECTURE.md` |
| Requirements, build, test, import, register, package, prebuilt runtime | `docs/BUILDING.md` |
| Environment variables, settings.json, launch options | `docs/CONFIGURATION.md` |
| Facts only an agent needs while working on an area | that area's `.agents/skills/<name>/references/` |
| Measured Steam facts, enabler features, status file | `steam-enabler/references/steam-client.md` |
| New Steam build procedure, anchor fields | `steam-enabler/references/anchor-maintenance.md` |
| `lsteamclient` facts, the overlay, validation through Steam | the `references/` of their skills |
| What the app's screens show, visual language, copy and accessibility rules | `app-ui/references/` |
| Release, signing, credentials | `docs/RELEASING.md` |
| Verified games, how to report one | `docs/GAMES.md` |
| FPS measurements and method | `docs/PERFORMANCE.md` |
| Licenses of bundled components | `docs/LICENSES.md`, `sbom.cdx.json` |
| lsteamclient patch rebase | `patches/lsteamclient/README.md` |
| Why a decision was taken | `docs/adr/` |

A value defined in code (a constant, a list, a default) is owned by the code; a doc names where it lives rather than
copying it, unless users need the value itself (as in CONFIGURATION.md).

## Steps

1. Find the owner in the table; edit there. If the fact already appears elsewhere, replace that copy with a link.
2. Write the current state for a reader who never saw the old one: no "now", "no longer", "was changed",
   "previously". History is in git; reasons are in ADRs.
3. A checkable claim names its check (command, path, log line, ADR); a number states how it was measured and on what
   (machine, Steam build, title, settings, run count), as the spec's opening paragraph does.
4. A changed decision gets a new ADR; an accepted ADR changes only its status line and links. Update the index row in
   `docs/adr/README.md`.
5. After a significant change, update `docs/STATUS.md` in an existing section; anything that needs the user goes under
   "User actions" (AGENTS.md). A known issue there is a short entry (symptom, whether open, workaround); its
   investigation goes in the references of the area's skill.
6. Check that relative links resolve and that no personal path (`/Users/<name>/...`) slipped in; write `~` or `$HOME`.

## Pitfalls

- Copying a list of files, flags, env vars or limits from code into prose: it goes stale with the next refactor.
- Editing an accepted ADR's body to match new code.
- Documenting a measurement without its environment, or annotating an outdated measurement instead of re-measuring it.
- Naming a user-visible artifact with a reserved word (CONTRIBUTING.md, "Naming").
