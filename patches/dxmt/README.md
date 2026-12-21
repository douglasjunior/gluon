# DXMT patches

Gluon builds DXMT from the source pinned as the `third_party/dxmt` submodule, with these patches applied in order by
`scripts/build-dxmt.sh` (`patch --fuzz=0`, so a patch that no longer fits fails loudly). Each message explains the
problem and the change. The alternatives to `0001` and why it was chosen are in [ADR
0047](../../docs/adr/0047-keep-dxmt-placed-memory-out-of-wines-executable-pages.md).

| Patch | Kind |
|---|---|
| `0001-dxmt-...` | The fix: placed memory of 32-bit processes in host pages of its own, marked as graphics memory and suballocated from shared slabs |
| `0002-fix-d3d11-...` | The fix: a draw call with no vertex shader bound is dropped, as in Direct3D, instead of crashing |
| `0003-feat-d3d11-...` | The feature: a swapchain on a window of another process gets its Metal layer from winemac's escapes (`patches/wine-arm64/winemac-metal-surface-escape.patch`) |

`0001` and `0002` are written to be sent upstream and are not submitted yet. `0002` fixes a check that is missing in
DXMT v0.81 and main. `0003` narrows DXMT pull request 166, closed unmerged, to windows of another process; a winemac
without the escapes, such as the `cx` variant's, keeps refusing those windows.

## Rebasing onto a new DXMT release

1. Move the submodule (`git -C third_party/dxmt checkout <tag>`, `git submodule update --init --recursive`), update the
   `gluon:tag` property of `dxmt` in `sbom.cdx.json`, run `scripts/deps.sh sync` and commit the gitlink and the SBOM.
2. Run `./scripts/build-dxmt.sh`. Patches that still apply need nothing.
3. For a patch that fails, apply it to a copy of the new tree by hand, check it still does what its message says, and
   regenerate it with `git format-patch --no-signature --no-stat --zero-commit` from a scratch repository.
4. Run `./scripts/smoke.sh` and validate a 32-bit game through Steam.

Drop a patch when upstream does what it says.
