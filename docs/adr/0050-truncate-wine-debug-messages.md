# 0050 — Truncate Wine debug messages instead of aborting

- Status: Accepted
- Date: 2026-12-12

## Context and Problem Statement

Wine builds each debug message in a 1024-byte buffer per thread, once in the Unix part of ntdll (`append_output` in
`dlls/ntdll/unix/debug.c`, which calls `abort()` when a message does not fit) and once in its PE part (`append_output`
in `dlls/ntdll/thread.c`, which raises `STATUS_BUFFER_OVERFLOW`). On macOS `dlerror()` lists every path dyld tried: each
`DYLD_FALLBACK_LIBRARY_PATH` entry (under Steam they include the GPTK `external` directory and Steam's `MacOS`
directory) and every rpath of every loaded image. win32u logs a failed load of the Vulkan loader with
`ERR("Failed to load %s: %s\n", libvulkan, dlerror())`, and the runtime ships no Vulkan loader, so Grand Theft Auto: San
Andreas died at start with `wine_dbg_output: debugstr buffer overflow` followed by an unhandled exception. Adding an rpath
to every Wine module ([0046](0046-ship-gstreamer-media-backend.md)) pushed the message over the limit on that machine,
but any long path on a user's Mac can do the same. Upstream Wine (`master` and `wine-11.0`) still aborts.

## Considered Options

- Keep the abort and keep every message short: shorten rpaths and library paths, or log without `dlerror()`.
- Raise the buffer size.
- Cut the message that does not fit, with a visible marker.

## Decision Outcome

Chosen option: "Cut the message that does not fit". `patches/wine-cx/debug-output-truncate.patch` (and the same patch
for the Wine 11 variant) makes both `append_output` functions keep what fits, end it with `...[truncated]` and keep the last byte of
the buffer for the newline, so the line is still written. A debug message must never kill a game, and a bigger buffer
only moves the limit while paths on a user's Mac have none; the length of `dlerror()` is outside Gluon's control.

### Consequences

- Good: a long path or library search list loses the end of one log line instead of the process.
- Good: `scripts/smoke.sh` ("a long debug message does not abort Wine") runs a sample that writes a 4000-byte line
  through the PE `__wine_dbg_output` (the path every PE module's `ERR` takes) and requires the process to finish and the line to end in the truncation marker; it
  failed with the abort before the patch.
- Bad: one more Wine patch to carry (upstream Wine aborts on such a message as of Wine 11.0).

## More Information

[0046](0046-ship-gstreamer-media-backend.md), [ARCHITECTURE.md](../ARCHITECTURE.md), `patches/wine-cx/`.
