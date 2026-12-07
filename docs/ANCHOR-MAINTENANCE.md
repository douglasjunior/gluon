# Maintaining enabler anchor files

Each Steam client build requires a validated `components/enabler/anchors/<build>.json` file. When a Steam update
changes `steam_build`, the enabler refuses `steamclient.dylib` and `webpatch` hooks until a new anchor file is added.

## Procedure for a new Steam build

1. **Read the new build ID** from Steam's manifest:

   ```bash
   grep -m1 '"version"' \
     "$HOME/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/package/steam_client_osx.manifest"
   ```

2. **Copy the previous anchor file** to `components/enabler/anchors/<new_build>.json` and update `"steam_build"` to
   `<new_build>`.

3. **Build and run `anchor_probe`** against the installed `steamclient.dylib`:

   ```bash
   make -C components/enabler probe
   build/enabler/anchor_probe \
     "$HOME/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamclient.dylib" \
     "components/enabler/anchors/<new_build>.json"
   ```

4. **Fix any failing verified anchors.** If `anchor_probe` exits non-zero, disassemble the failing function in the
   arm64 slice (`otool -tvV -arch arm64` or `llvm-objdump --macho --disassemble --arch-name=arm64`) around the
   anchor string xref, update the affected scan window, offset, or immediate in `<new_build>.json`, and re-run
   `anchor_probe` until all four locators report `OK` and it exits `0`.

5. **Confirm `unverified_layout` and `webpatch`:**
   - Check the three disassembly groups printed by `anchor_probe` (`BDispatchMessage`/`BAsyncSend` for message/header
     offsets, `GetOSListOverrideForApp`/`InternalSpecifyCompatTool`/`Validate` for `CompatTool_t` and `CUtlHashMap`
     strides/offsets, and `ThreadedBroadcastNotification` for `MessageLite` vtable slots).
   - Verify the three `webpatch.anchors` strings and `(0,<mod>.<fn>)()` gate pattern still appear in
     `~/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamui/*.js`.

6. **Validate:** run `make -C components/enabler test`, `./scripts/lint.sh --strict`, and launch Steam in try-out
   mode confirming all six features report `"ok"` in `~/Library/Application Support/gluon/steam-status.jsonl`.
