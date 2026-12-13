# 0033 — Distribute compiled lsteamclient under Steamworks SDK and LGPL terms

- Status: Amended by [0040](0040-valve-steamclient-native-image-with-lsteamclient-trampolines.md)
- Date: 2026-12-07

## Context and Problem Statement

[ADR 0011](0011-license-gpl-3-or-later.md) stated that Valve's Steamworks bridge (`lsteamclient`) could not be
committed or shipped and would be built locally from source. In practice, `scripts/build-steam.sh` compiles
`lsteamclient.dll` (i386 and x86_64) and `lsteamclient.so` (x86_64 Unix) into `dist/gluon/lib/wine/`, and both the
prebuilt runtime (`runtime.yml`) and `Gluon.app` (`package-app.sh`) ship those compiled binaries so end users do not
need `mingw-w64` or a Wine build environment.

## Considered Options

- Stop shipping compiled `lsteamclient` binaries and require every end user to compile them locally.
- Keep distributing the compiled `lsteamclient` binaries in the runtime and `Gluon.app`, as Proton and its forks do,
  and document the exact source, license terms, and residual risk honestly.

## Decision Outcome

Chosen option: "Keep distributing the compiled `lsteamclient` binaries and document the terms and risk honestly",
amending [ADR 0011](0011-license-gpl-3-or-later.md).

- **What is distributed:** compiled `lsteamclient.dll` (`i386-windows` and `x86_64-windows`, copied as
  `steamclient.dll` and `steamclient64.dll`) and `lsteamclient.so` (`x86_64-unix`, symlinked as `steamclient64.so`)
  inside the prebuilt runtime and `Gluon.app/Contents/Resources/runtime/`.
- **Source and patches:** built from `ValveSoftware/Proton` `lsteamclient/` at pinned commit
  `164e0ccd2ea2b1ec2e5d08dc97f65b184c2539ca` (`proton-lsteamclient` in `sbom.cdx.json`), with Gluon's patches in
  `patches/lsteamclient/` and C helpers in `components/lsteamclient-compat/`.
- **Applicable terms:** the Steamworks SDK License shipped inside that Proton `lsteamclient/` tree (section 1.1(a)
  source use to develop Licensee Software; section 1.1(b) redistribution of `redistributable_bin` only; section 2.4 no
  reverse engineering or replacement) together with LGPL-2.1-or-later for Wine-derived files (such as `cxx.h` and Wine
  unixlib glue).
- **Residual risk:** the Steamworks SDK License does not explicitly grant third-party redistribution of these compiled
  `lsteamclient` binaries outside Valve's own distribution; Gluon follows the established practice of Proton and its
  forks.
- **Response if Valve objects:** Gluon will promptly remove the compiled `lsteamclient` binaries from future releases
  and prebuilt runtimes and switch to local user-side builds or a Valve-sanctioned alternative.

### Consequences

- Good: `Gluon.app` works out of the box without a developer toolchain; `LICENSES.md`, `SOURCE.txt`, and ADRs match what
  is actually shipped.
- Bad: carries the documented third-party redistribution risk for compiled `lsteamclient` binaries.

## More Information

Amends [ADR 0011](0011-license-gpl-3-or-later.md). See [LICENSES.md](../LICENSES.md) and `scripts/package-app.sh`.
