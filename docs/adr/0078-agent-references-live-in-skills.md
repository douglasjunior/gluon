# 0078. What an agent works from lives in the skills; docs/ is for people

- **Status:** Proposed
- **Date:** 2026-12-23

## Context

`docs/` held two kinds of text: pages for users, contributors and the maintainer, and working references (the measured
facts about Steam, the anchor file procedure, the UI design) that agents need while they change one area. An agent
finds a skill by its description, but a page in `docs/` only when something sends it there. No skill named the UI design
reference, and the "Report a problem" dialog was written without updating it; a review found that. The Steam
specification was one page for four areas, so work on the overlay loaded the enabler's facts too.

## Considered options

1. Keep everything in `docs/` and link it from the skills.
2. Move every page an agent reads into skills.
3. Move the pages only agents work from, split by the skill that uses them, and keep in `docs/` what people read.

## Decision

Option 3. A skill's `references/` own the facts that work on its area needs. `docs/` keeps what people read, even when
agents read it too: building, configuration, architecture, games, performance, licenses, releasing, status and the
ADRs. Skills link to those pages.

- The Steam specification is split over the enabler, `lsteamclient`, overlay and validation skills.
- The anchor file procedure is in the enabler skill.
- The UI design reference is in a new skill, `app-ui`, split into the design language and the screens.

One place per fact still holds: a reference replaces the page, it does not copy it.

## Consequences

- An agent gets the references of the area it changes, and not those of the others.
- People who look for these facts find them under `.agents/skills/`, a folder some tools hide.
- ADRs link into `.agents/skills/`; only their links changed.
