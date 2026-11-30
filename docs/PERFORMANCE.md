# Performance

Goal: best performance for games up to DirectX 11 using the thinnest translation layers available today.

## Stack decision

| Layer | Choice | Why | Rejected alternatives |
|---|---|---|---|
| x86 -> ARM | Rosetta 2 (x86_64 Wine) | Hardware-assisted (TSO memory ordering in silicon), AOT-translated Mach-O code, no extra runtime to ship. Wine itself and its unix libs are translated ahead of time; the game's PE code is translated by Rosetta's JIT when Wine maps it. | FEX-Emu + ARM64EC Wine: no TSO hardware use on Apple cores unless the OS exposes it, and FEX needs 4 KiB guest pages while macOS arm64 uses 16 KiB pages (extra emulation of page granularity, no native `mmap` fixed-address semantics for PE sections). Promising (M7) but not production-ready on macOS. |
| D3D10/11 | DXMT -> Metal | One translation hop (DXBC -> AIR -> Metal), native Metal command encoding, persistent shader/PSO cache. | DXVK + MoltenVK/KosmicKrisp: two hops (D3D -> SPIR-V -> MSL/Metal), Vulkan layer overhead, argument-buffer/emulation costs. D3DMetal: highest quality but cannot be redistributed (import-only, D3D12 focus). |
| D3D9 | wined3d (GL) | Only working path today (macOS OpenGL 4.1 is itself a Metal-backed shim). | DXVK+KosmicKrisp (not built yet), would remove the GL layer. |
| Wine base / sync | CodeWeavers LGPL Wine 26.3.0 + msync (`WINEMSYNC=1` default) | Ships msync (mach semaphores) and the macOS `%gs` model GPTK needs; ~+19% FPS on Little Nightmares. | Upstream Wine 11: no msync (port rejected as multi-day), no D3DMetal compatibility. |

## Benchmark method

`scripts/bench.sh <captain-spirit|little-nightmares|guacamelee|witcher3|appid:relative/exe> [tag]`
launches the game exactly like Steam does (`gluon waitforexitandrun`, with `gluon_bridge.exe`), waits `WARMUP` seconds
(default 60), then samples for `DURATION` seconds (default 40) and appends one line to `build/bench/results.tsv`
(raw data in `build/bench/`).

- **FPS (D3D11/DXMT):** Apple's Metal HUD logging. `MTL_HUD_ENABLED=1 MTL_HUD_LOG_ENABLED=1` make `libMTLHud` write os_log lines
  `metal-HUD: <presented-frame-counter>,...` about once per second (subsystem `com.apple.metal.hud`, category `Logging`; verified on macOS 27.2).
  The harness runs `/usr/bin/log stream` (note: in zsh `log` is a builtin, use the full path) and computes frames/second from the counter deltas,
  plus the minimum one-second FPS. `MTL_METRICS_LOG_TIMING_FILE` did not produce output.
- **FPS (D3D9/wined3d):** the Metal HUD does not see OpenGL; the harness sets `WINEDEBUG=-all,+fps` and averages wined3d's
  `approx N fps` lines (every 1.5 s).
- **CPU% / RSS:** `ps cputime` delta of the game process over the window; max RSS sampled every 2 s.
- **Caveat 1 - display must be awake.** While the screen is locked or asleep (user away) the Metal layer does not present and the HUD
  counter stalls; the harness then prints `fps=NA`. It starts `caffeinate -d -u`, which is not always enough on a locked screen.
  The FPS numbers below were taken while the display was awake; CPU/RSS are valid either way.
- **Caveat 2 - menus.** Games idle at menus; menu FPS (often vsync- or engine-capped) is still a valid A/B metric but understates GPU-bound scenes.
- **Caveat 3 - noise.** Single runs, a Wine build (`make`/`clang` spike) was sometimes running (`build_load` column = process count).
  Differences below ~10% are noise.

## Results

| Game (API) | Config | FPS avg (min 1 s) | CPU % | RSS MB |
|---|---|---|---|---|
| Captain Spirit (UE4, D3D11) | baseline (stock Wine logging, DXMT info log) | 40.5 (7.7) | 183 | 1769 |
| | `GLUON_LOG=2` (same as baseline, A/B control) | 42.0 (28.8) | 300 | 1508 |
| | **new defaults** (`WINEDEBUG=-all`) | **54.8** (14.3) | 247 | 2173 |
| Little Nightmares (UE4, D3D11) | baseline | 58.8 (43.2) | 189 | 1278 |
| | new defaults / `GLUON_LOG=2` | NA (display asleep) | 222 / 225 | 1303 / 1208 |
| Guacamelee! (D3D9, wined3d) | `WINEDEBUG=err+all,fixme+all,+fps` | 118.6 (114.4) | 293 | 263 |
| | **new defaults** (`WINEDEBUG=-all,+fps`) | **140.2** (135.4) | 281 | 265 |

Guacamelee repeat: `fixme` logging 114.8 fps vs new default 132.6 fps (same direction, +15%). The Witcher 3 (292030) was still downloading (~64 GB pending) so it is not benchmarked yet; `scripts/bench.sh witcher3` is ready (it uses `bin/x64/witcher3.exe`).

## Wine base A/B/C (2026-11-29, `build/bench/results.tsv`)

A = upstream Wine 11 (`dist/gluon-wine11`), B = CodeWeavers Wine without msync, C = CodeWeavers Wine with `WINEMSYNC=1`. FPS avg (min 1 s), two runs where noted, display awake, no other builds running.

| Game | A: Wine 11 | B: CX, no msync | C: CX + msync |
|---|---|---|---|
| Captain Spirit (D3D11/DXMT) | 82.7 (12.8), 69.5 (58.2) | 71.3 (66.3), 70.8 (61.3) | 88.3 (62.2), 66.3 (57.0) |
| Little Nightmares (D3D11/DXMT) | 96.0 (93.5), 112.6 (104.8) | 112.3 (54.5), 115.5 (107.6) | 123.9 (115.7), 124.3 (110.6) |
| Guacamelee! (D3D9/wined3d) | 120.0 (vsync cap) | 120.0 | 120.0 |

Guacamelee overlay A/B (menu runs, 30 s warm-up, wined3d +fps; noisy because the fps channel is uncapped when the window is occluded): no overlay 97.6 / 480 (a-none1/2); Steam overlay + shim 65.4 (min 37.9, flickering black artifacts) / 73.4 (b-ovl-shim1/2); overlay without shim 460 / 174 (c-ovl-noshim1/2). User in-game readings with the Steam FPS counter: 30 fps (earlier, overlay+shim), 70-90 and 50-60 fps (overlay+shim runs, gameplay, not mixed into the table). Root cause: NotProton's shim replaces NSOpenGLContext flushBuffer with the overlay's CGLFlushDrawable, which costs fps and corrupts frames on this GL title. Fix: APP_QUIRKS 275390 sets GLUON_NO_OVERLAY_SHIM=1 (Valve overlay still injected, shim skipped). Pending: user visual validation in gameplay.

Little Nightmares: msync gives about +19% over Wine 11 run 1 (+8% over run 2 and over B) with a much steadier minimum. Captain Spirit is noisy (run-to-run spread larger than the A/B/C difference). Guacamelee is capped at 120 fps by vsync, so only CPU differs. msync is therefore the launcher default (`GLUON_MSYNC=0` disables, an explicit `WINEMSYNC` wins). No crashes were seen with msync.

## What changed (and why)

1. `launcher/gluon`: `WINEDEBUG` defaults to `-all` (Wine's default prints every `fixme`/`err`; UE4 titles emit thousands of lines per second which cost
   CPU and disk I/O). `GLUON_LOG=1` -> `err+all`, `GLUON_LOG=2` -> `err+all,fixme+all`; an explicit `WINEDEBUG` always wins.
   `GLUON_LOG_FILE` overrides the log path. Measured gain: +30% FPS on Captain Spirit, +18% on Guacamelee (A/B above).
2. `launcher/gluon`: `DXMT_LOG_LEVEL=error` and `DXMT_SHADER_CACHE_PATH=~/Library/Caches/gluon/dxmt/<appid>`: DXMT's shader
   cache is persistent (SQLite, `shaders_<metalver>.db`); its default location is the per-user `DARWIN_USER_CACHE_DIR` keyed by exe name. The explicit path
   makes it visible, per-game and deletable. First run compiles shaders (stutter); later runs hit the cache.
3. `scripts/bench.sh`: the harness.

## Investigated, not changed

- **Wine build flags:** `build/wine/Makefile` already has `CFLAGS = -g -O2` (`-fcf-protection=none -fno-stack-protector`). `-g` only adds debug info (size, no runtime cost); no rebuild needed.
- **msync (marzent/wine-msync):** last commit 2024-08-13; patches target CrossOver 22/23, Wine devel (~9.x) and Staging. `git apply --check msync-devel.patch`
  against our Wine 11 tree fails in 30 files (server object types, `server/protocol.def`, `trace.c`, ntdll sync code, all reworked in Wine 10/11 with `inproc_sync`).
  It is a 176 KB patch that touches every waitable server object; a port is a multi-day task, not "modest effort". Wine 11 already moved many sync
  primitives in-process (ntsync-style, Linux fast path only), so the remaining win is on the macOS wineserver round-trips. Left as the top opportunity.
- **Rosetta:** `bin/wine` and `wineserver` are plain x86_64 Mach-O (translated and cached by Rosetta AOT). Wine 11 reserves the low address space itself
  (no `-pagezero_size` hacks needed for Rosetta). PE game code is mapped by Wine, so Rosetta translates it via JIT; this is inherent. Nothing in the launcher
  forces JIT-only paths. Candidate: `ROSETTA_ADVERTISE_AVX=1` (macOS 15+) for AVX-using titles; untested.
- **Retina:** winemac.drv `RetinaMode` is off by default (`HKCU\Software\Wine\Mac Driver`), i.e. the game renders at point resolution and macOS upscales.
  That is the fastest setting and the one we ship; `RetinaMode=y` renders at native pixels (~4x pixels on a 2x display) and costs GPU time. Not benchmarked
  (display was asleep).
- **wined3d:** `csmt` (command stream thread) is already enabled by default in Wine 11 (`WINED3D_CSMT_ENABLE`), shader backend is GLSL.
  Nothing better to set; `MaxVersionGL` left at the driver's 4.1.
- **DXMT options:** `d3d11.preferredMaxFrameRate` (Metal-driven frame pacing, off by default), `DXMT_METALFX_SPATIAL_SWAPCHAIN=1` +
  `d3d11.metalSpatialUpscaleFactor` (render low, upscale): both are opt-in via `DXMT_CONFIG`/environment and trade quality, so not forced.

## Remaining opportunities

1. (Done) msync via the CodeWeavers LGPL Wine base, enabled by default.
2. Native ARM64 Wine + FEX (M7) to drop Rosetta JIT cost on PE code.
3. KosmicKrisp-backed DXVK for D3D9 to replace GL.
4. Rerun the harness with the display awake for FPS on all games, Retina A/B, and `DXMT_METALFX_SPATIAL_SWAPCHAIN`.
