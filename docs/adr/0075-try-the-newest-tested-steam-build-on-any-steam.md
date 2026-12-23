# 0075 — The enabler tries the newest tested Steam build's anchor file on any Steam

- Status: Proposed
- Date: 2026-12-22

## Context and Problem Statement

The enabler installed its hooks only when an anchor file recorded the UUID of the running `steamclient.dylib`
([0058](0058-steam-build-identified-by-steamclient-uuid.md), [0035](0035-steam-build-data-and-repository-checks.md)).
Steam updates itself, so every new build left Gluon without any binary feature and no game opened through it until a
Gluon release. When Steam went from build 1797451042 to 1797911173, the two anchor files differed only in
`steam_build` and `steamclient_uuid`: every locator found its code in the new binary. A Steam too old to run is one the
client makes the user update, so the builds worth following are the newest ones.

## Considered Options

- Keep refusing a build without an anchor file, and deliver anchor files faster
- Try the newest tested build's anchor file on any build
- Choose among the anchor files of several tested builds

## Decision Outcome

Chosen option: "Try the newest tested build's anchor file on any build", because the locators already search the
binary that runs and fail on missing or ambiguous evidence, so a refusal by UUID disabled features that work.

1. **One reference.** The enabler uses the anchor file with the highest `steam_build` (a number) for whatever
   `steamclient.dylib` runs; of two files with one build, the last in name order. Gluon ships one file and replaces it
   when a newer build is tested; it keeps no history.
2. **The UUID only says whether the build was tested.** Nothing is refused because of it. The status lines carry
   `reference_build`, `tested` and, on a start line, `steamclient_uuid`, in place of `steam_build`; once
   `steamclient.dylib` is loaded they describe the mapped image, the one the locators search, so the comparison of that
   image with the file read at start no longer refuses anything.
3. **A feature fails alone.** A locator that finds nothing, or ambiguous evidence, disables its feature and the ones
   that depend on it (`compat_webui` on `compat_enable`, `native_build_check` on `oslist_override`). None depends on
   the Compatibility page's `compat_webui` or `webpatch`, so a game still opens without them.
4. **Gluon.app speaks only when something fails.** On an untested build its notice says that Steam is newer than the
   versions this Gluon knows and that Gluon needs to be updated; on a tested one, as before; when the running binary's
   UUID could not be read (`tested` is `null`), that the build could not be identified.
5. **A crash loop stops.** After two starts in a row in which Steam crashed with an untested build hooked, the enabler
   hooks that build no more and reports its features failed, until Steam, the reference or Gluon changes. The evidence
   is the minidump of Steam's own crash handler: an exception stream, the recorded process (pid and start time) and a
   time soon after the start. `steam_osx` decides in its constructor, on the `steamclient.dylib` on disk, so that the
   processes it starts follow the same decision, and records an attempt only when it hooks. Measured on build 1797911173: a bad pointer in `steam_osx` left such a dump, a failed
   assertion left one without the stream, a signal from outside left none, and macOS kept no crash report of the
   first. The rules are in the spec, "Crash loop on an untested build".

For item 5, a marker that the process removes on exit, and Steam's own `.crash` file, were rejected: a force quit or a
power cut would read as a crash. The guard is exempt on a tested build, where a crash is no sign that the reference
does not fit. It takes two crashes because one can be Steam's own, and it counts only crashes of a start (300 seconds:
update check, login, library), so a crash after hours of use does not keep the features off.

### Consequences

- Good: a Steam update that only moves code needs no Gluon release.
- Bad: the values no code confirms (`unverified_layout`, and by-hand checks of `native_build_check`) are used on builds
  nobody checked them on. A moved one can misbehave or crash Steam. A crash at start is stopped after two; a later one
  is not, and `GLUON_ENABLER_DISABLE`, or opening Steam without Gluon, is the way out. The values are not all confined
  to a choice on the Compatibility page:
  - on every WebUI message, from Steam's start: `req_msg_stack_size`, the size of the request the dispatch hook builds
    on its stack;
  - written at install into the enabler's own vtable, whose slots Steam calls when `NotifyStateChanged` is broadcast,
    after a choice on the Compatibility page and after any `InternalSpecifyCompatTool` call of Steam's own (when Steam
    makes those was not measured): `vtable_type_name_slot`, `vtable_serialize_slot`;
  - while answering `GetCompatTools` or `SpecifyCompatTool`, which the Steam UI sends (from which screens was not
    measured): `msg_type_offset`, `hdr_eresult_offset`, `hdr_flags_offset`, `hdr_flags_mask`, `vtable_dtor_slot`,
    `map_node_key_offset`, `mapping_name_offset`, and `specify_priority` for a choice only;
  - when a CEG service call fails at a game launch: `result_failed`;
  - `msg_body_vec_bytes` is only checked when the anchor file loads;
  - the assumptions of `native_build_check` are used from Steam's start.
- Bad: the guard depends on where Steam writes its minidumps and what they hold. If Steam changes that, it stops
  nothing.
- Neutral: a Steam older than the reference is reported like a newer one; the enabler reads no build id from Steam
  ([0058](0058-steam-build-identified-by-steamclient-uuid.md)).

## More Information

Amends item 1 of [0058](0058-steam-build-identified-by-steamclient-uuid.md), item 1 of
[0035](0035-steam-build-data-and-repository-checks.md) (which carries the rule
[0029](0029-steam-integration-hardening-and-guardrails.md) stated) and the unvalidated-build policy of
[0028](0028-own-enabler.md). The procedure for a new build is in [anchor-maintenance.md](../../.agents/skills/steam-enabler/references/anchor-maintenance.md).
