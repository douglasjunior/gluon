# Maintaining enabler anchor files

Each Steam client build requires a validated `components/enabler/anchors/<build>.json` file. When a Steam update changes
`steam_build`, the enabler refuses `steamclient.dylib` and `webpatch` hooks until a new anchor file is added.

## Procedure for a new Steam build

1. **Read the new build ID** from Steam's manifest:

   ```bash
   grep -m1 '"version"' \
     "$HOME/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/package/steam_client_osx.manifest"
   ```

2. **Copy the previous anchor file** to `components/enabler/anchors/<new_build>.json` and update `"steam_build"` to
   `<new_build>`.

3. **Build and run `anchor_probe`** against the installed `steamclient.dylib` (it also probes `steamservice.dylib`
   next to it, for `ceg_servicecall`):

   ```bash
   make -C components/enabler probe
   build/enabler/anchor_probe \
     "$HOME/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamclient.dylib" \
     "components/enabler/anchors/<new_build>.json"
   ```

4. **Fix any failing verified anchors.** If `anchor_probe` exits non-zero, disassemble the failing function in the arm64
   slice (`otool -tvV -arch arm64` or `llvm-objdump --macho --disassemble --arch-name=arm64`) around the anchor string
   xref, update the affected scan window, offset, or immediate in `<new_build>.json`, and re-run `anchor_probe` until
   every locator reports `OK` and it exits `0`.

5. **Confirm the values the probe cannot verify.** `anchor_probe` prints them after the verified fields, with the
   address of the function where each group is used. Disassemble that function and check the offsets in its loads and
   stores; then confirm the behavior in Steam (step 6), which is where a wrong value shows up:

   | Fields (`unverified_layout`) | What they are | Where they are used | A wrong value shows up as |
   |---|---|---|---|
   | `req_msg_stack_size`, `req_invalid_offset`, `msg_header_offset`, `msg_type_offset`, `hdr_*` | Size of Steam's protobuf message object, its "invalid" flag byte, header pointer, message type, and the header's target name, result and flag fields | `BDispatchMessage` and `CProtoBufMsg::BAsyncSend` | The compatibility picker never fills, or Steam logs `no handler for message` for `CompatManager.*` |
   | `msg_body_vec_bytes` | Size of the reply body vector object at `msg_body_vec_offset` (on 1794536281 it ends the 96-byte reply: 80 + 16) | The reply constructor's stores that initialize the vector | The load check rejects the file, or replies arrive empty |
   | `tools_vec_*`, `tool_*` | Layout of `CCompatManager::m_vecCompatTools` and of each tool entry (name and display name strings) | `CCompatManager::Validate` (string `m_vecCompatTools`) and `GetOSListOverrideForApp` | The picker lists no tools or garbled names |
   | `map_*`, `mapping_name_offset` | Layout of `m_mapAppMappings` (hash map nodes, count, key and value) and the tool name in a mapping | `CCompatManager::Validate` (string `m_mapAppMappings`) and `InternalSpecifyCompatTool` | The picker does not show the tool a game uses |
   | `specify_priority` | Priority of a per-game choice (250 on 1794536281; the global default has 75, as Steam's `compat_log.txt` prints for each mapping) | `InternalSpecifyCompatTool` | A choice made in the picker loses to the global default |
   | `vtable_*_slot` | Slots of the protobuf `MessageLite` vtable Steam calls on a notification | `ThreadedBroadcastNotification` | The picker does not refresh after a change; Steam may crash on the notification |
   | `cpp_string_sso_flag_offset` | Position of libc++'s short-string flag byte (23 for a 24-byte `std::string`) | Any code reading a message target name | Requests are not recognized |
   | `ceg_servicecall.unverified_layout.result_failed` | The service-call result Steam for Linux returns when `steamservice.exe` fails (13); macOS has no such path to read it from | `steamservice.so` of Valve's `bins_ubuntu12` package, the compatibility-tool call path | A failed CEG service call is reported to Valve with the wrong result |

   For `webpatch`, check that every file in `webpatch.files` exists under
   `~/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamui/` and contains each string in
   `webpatch.anchors`, preceded within `gate_scan_back` characters by a `(0,<mod>.<fn>)()` gate. If the UI code moved to
   another file, list that file instead.

6. **Validate:** run `make -C components/enabler test`, `./scripts/lint.sh --strict`, and launch Steam in try-out mode
   confirming that the features report `"ok"` in `~/Library/Application Support/gluon/steam-status.jsonl`. `webpatch`
   may stay `"pending"` when Steam serves its UI from its cache and never opens the scripts; that is not a failure, and
   it turns `"ok"` on a start where Steam reads them (as after a Steam update).
