---
name: overlay-shim
description: How to change Gluon's Steam overlay shim (components/overlay-shim) and the separate overlay GL fix (components/overlay-glfix) - install order, Objective-C hooking through objc_hook, Metal 3 trigger, Metal 4 bridge, pipeline variants, input blocking, limits, tests and live checks. Use when adding or changing an overlay hook, or when the Steam overlay is missing, draws nothing, has wrong colors on HDR, slows a game down or leaves input stuck.
---

# Overlay shim

Owning docs: the spec's "Overlay shim" section (what the shim must do and the measured facts about Valve's overlay,
[STEAM-INTEGRATION-SPEC.md](../../../docs/STEAM-INTEGRATION-SPEC.md#overlay-shim)), ADR 0027 (why the GL fix is a
separate library), CONFIGURATION.md for the opt-outs. Each module's header states its contract; read it before
changing the module.

## Adding or changing a hook

1. Put the decision (which formats, events, shaders) in a pure function in `overlay_policy.m` and test it in
   `tests/overlay_pure_test.m`.
2. Hook only through `objc_hook.h`: `gluon_objc_hook_method` for one selector on a known class,
   `gluon_objc_hook_class` with a `GluonClassHookRegistry` for classes found at run time (drawables, encoders). No
   other file calls `method_setImplementation` or similar.
3. Find Metal 4 classes and selectors through the ObjC runtime, never Metal 4 SDK headers; the code must build for the
   deployment target in `components/native.mk` with `-Werror=unguarded-availability-new`.
4. Capacities come from `overlay_limits.h`; on overflow drop or evict and log once with
   `gluon_overlay_log_overflow_once`. Pointer-keyed tables use `ptr_ring.h`.
5. Add the install call in `gluon_overlay_shim_install` (`overlay_shim.m`) where its ordering comment says. The single
   dyld add-image callback (`on_dyld_image_added`) is registered last; an image-time action extends it, never a second
   callback.
6. Exports stay exactly `gluon_overlay_shim_install` and `gluon_overlay_shim_set_active` (checked by `lint.sh`).
7. Test the ObjC behavior in `tests/overlay_objc_test.m` with fake classes, never real `NSApplication` or Metal
   classes; add the new `.m` to `OBJC_TEST_SRCS` in the Makefile. Run `make -C components/overlay-shim test` and
   `./scripts/lint.sh`.
8. Validate through Steam on a title of each present path touched: OpenGL/wined3d (D3D9), Metal 3 (DXMT, D3D11) and
   Metal 4 (D3DMetal, D3D12); HDR changes on an HDR title. The spec's opening lists the titles used.

## Pitfalls

- An ObjC hook stores the original IMP before the hook can run and never frees a hook that may be running;
  `objc_hook.h` documents the guarantees. Do not hand-roll a swizzle to "just" hook one more method.
- Never call a foreign IMP (Steam's swizzled `-[NSApplication init]`, Metal) while holding a shim lock.
- Valve's overlay creates all its pipelines before opening any render encoder (spec, "Facts about Valve's overlay");
  encoder tracking relies on that order. Re-measure before changing it.
- Log through `gluon_overlay_log` (prefix `gluon: overlay:`), once per state change, never per frame.
- The GL fix (`overlay-glfix`) stays plain C with no ObjC, Metal or AppKit and does not depend on the shim; both share
  only `components/shared/macho_rebind.h`.

## Live diagnosis

- The overlay and the shim are loaded into the game's process by `components/overlay-loader` (spec, "Overlay
  loading"), not by `lsteamclient`; `last-run.log` shows `gluon: overlay: loader: loaded <path>` for each library.
  No such line: Steam did not pass `STEAM_DYLD_INSERT_LIBRARIES`, `lib/libgluon_overlay_loader.dylib` is missing from
  the runtime, or the game was not started through `gluon_bridge.exe` (`waitforexitandrun`).
- `last-run.log` shows `gluon: overlay: shim installed`, the `metal3:` decision, and `active=1 (input blocked)` when
  Shift+Tab opens the overlay. No `shim installed` line but loader lines: check that `GLUON_OVERLAY_SHIM` was set
  (CONFIGURATION.md).
- An overlay that activates but draws nothing: first rule out leftover game processes (spec, "Validating through
  Steam").
- FPS cost or decay: measure with and without the shim (`overlayShim: false` in `settings.json` or
  `GLUON_NO_OVERLAY_SHIM=1`) using the method in [PERFORMANCE.md](../../../docs/PERFORMANCE.md).
