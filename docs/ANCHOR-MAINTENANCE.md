# Maintaining enabler anchor files

Each build of Steam's `steamclient.dylib` requires a validated `components/enabler/anchors/<build>.json` file that
records the binary's arm64 `LC_UUID` as `steamclient_uuid`
([ADR 0058](adr/0058-steam-build-identified-by-steamclient-uuid.md)). When a Steam update changes that binary, no file
matches, and the enabler refuses `steamclient.dylib`, `ceg_servicecall` and `webpatch` hooks until a new anchor file is
added.

## Procedure for a new Steam build

1. **Read the UUID and the build id label.** The UUID is the arm64 line of:

   ```bash
   dwarfdump --uuid \
     "$HOME/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamclient.dylib"
   ```

   The build id is only the file's name and `steam_build` label: take it from the `"version"` of the manifest in
   `Steam.AppBundle/Steam/Contents/MacOS/package/` that Steam installed most recently (`ls -t`). Steam names the
   manifest after the package variant, so more than one can be there.

2. **Copy the previous anchor file** to `components/enabler/anchors/<new_build>.json` and set `"steam_build"` to
   `<new_build>` and `"steamclient_uuid"` to the arm64 UUID from step 1 (upper case, as `dwarfdump` prints it). Delete
   the previous file if its binary is no longer one Gluon supports; two files with the same UUID are an error.

3. **Build and run `anchor_probe`** against the installed `steamclient.dylib` (it also probes `steamservice.dylib`
   next to it, for `ceg_servicecall`):

   ```bash
   make -C components/enabler probe
   build/enabler/anchor_probe \
     "$HOME/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamclient.dylib" \
     "components/enabler/anchors/<new_build>.json"
   ```

   The probe prints `steamclient_uuid: OK` first; on a mismatch it fails and prints the binary's UUID. Under "read from
   the code" it prints the values the locators took from the instructions: the compatibility manager's `flag_offset`;
   the `compat_webui` `tools_vec_offset`, `mappings_map_offset` and tool entry layout (`tool_entry_stride`,
   `tool_name_offset`, `tool_display_name_offset`); the `ceg_extract` path, app id, GUID and flags offsets; and the
   `native_build_check` app lookup (`app_cache_slot`, `app_list_offset`, `app_cache_wait`, `app_list_find`) and the
   OS type Steam asks its build check about (`build_os_type`). For that feature it also prints, on the line before
   "read from the code", the addresses of the functions it located: the platform check, the build check and the guard's
   `os_type` and `os_compat`. None of these values and addresses is in the anchor file, so no edit is needed when they
   move; a locator whose evidence is missing or ambiguous fails instead, and that is the case to fix in step 4.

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
   | `msg_body_vec_bytes` | Size of the reply body vector object at `msg_body_vec_offset` | The reply constructor's stores that initialize the vector | The load check rejects the file, or replies arrive empty |
   | `tools_vec_elems_offset`, `tools_vec_count_offset` | Element pointer and count positions of `CCompatManager::m_vecCompatTools` | `CCompatManager::Validate` (string `m_vecCompatTools`) and `GetOSListOverrideForApp` | The picker lists no tools or garbled names |
   | `map_*`, `mapping_name_offset` | Layout of `m_mapAppMappings` (hash map nodes, count, key and value) and the tool name in a mapping | `CCompatManager::Validate` (string `m_mapAppMappings`) and `InternalSpecifyCompatTool` | The picker does not show the tool a game uses |
   | `specify_priority` | Priority of a per-game choice (250; the global default has 75, as Steam's `compat_log.txt` prints for each mapping) | `InternalSpecifyCompatTool` | A choice made in the picker loses to the global default |
   | `vtable_*_slot` | Slots of the protobuf `MessageLite` vtable Steam calls on a notification | `ThreadedBroadcastNotification` | The picker does not refresh after a change; Steam may crash on the notification |
   | `cpp_string_sso_flag_offset` | Position of libc++'s short-string flag byte (23 for a 24-byte `std::string`) | Any code reading a message target name | Requests are not recognized |
   | `ceg_servicecall.unverified_layout.result_failed` | The service-call result Steam for Linux returns when `steamservice.exe` fails (13); macOS has no such path to read it from | `steamservice.so` of Valve's `bins_ubuntu12` package, the compatibility-tool call path | A failed CEG service call is reported to Valve with the wrong result |

   For `native_build_check`, check what the hook assumes beyond what the locator proves ([ADR
   0064](adr/0064-mac-builds-that-cannot-run-do-not-count-as-native.md)). The locator proves that every call or tail
   call to the platform check passes a constant third argument, 1 only from inside the tracking functions (each the
   function the image's function starts, `LC_FUNCTION_STARTS`, put its name's reference in, at most `tracking_scan_back`
   bytes from its start, and read up to `tracking_scan_window` bytes), and that no code takes either check's address
   (with an adrp/add pair or adr); that every path from the platform check's start goes through the wait and find (no
   branch back or past them, no jump through a register, no return before find), with the list from one slot, and that
   find gets the app id the platform check got; and that a caller passes the build check what find returned, on every
   path from it, and a constant OS type (`build_os_type`) behind a guard that compares the result of one call
   (`os_type`) with it through another (`os_compat`). Each value counts only when no direct branch from elsewhere jumps
   between where it is set and the call. When the feature is located, the probe prints, under "Not verifiable by the
   probe", the symbols the guard's two stubs import: check they are `_GetOSType` and `_OSTypesAreCompatible`. By hand:
   the platform check takes the apps object, the app id and the question in `x0`, `w1` and `w2` and returns a bool; the
   build check takes the app's info and the OS type in `x0` and `w1` and returns a bool; neither check's address is
   stored in data (a vtable); `app_cache_wait` waits for Steam's app info cache
   (`CAppInfoCache::BlockOnInitialization`), the platform check's own lookup calls it before find, and it is not paired
   with a release. A wrong one shows up as Steam running the Mac build of a 32-bit-only game (`Tool 0 "" is unknown` in
   `compat_log.txt`), as `AppError_29` when it is launched, or as every Mac game going to Gluon.

   For `webpatch`, check that each string in `webpatch.anchors` occurs in some script under
   `~/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamui/`, preceded within
   `gate_scan_back` characters by a gate: `(0,<mod>.<fn>)()`, or `<fn>()` where the script imports `<fn>` (`import{...,
   <name> as <fn>,...}from"..."`). The scripts are named by content hash and change with every UI update, so no file
   name is recorded. A string that occurs without a gate in front is fine when another occurrence has one.

6. **Validate:** run `make -C components/enabler test`, `./scripts/lint.sh --strict`, and launch Steam in try-out mode
   confirming that the features report `"ok"` in `~/Library/Application Support/gluon/steam-status.jsonl`. `webpatch`
   may stay `"pending"` when Steam serves its UI from its cache and never opens the scripts; that is not a failure, and
   it turns `"ok"` on a start where Steam reads them (as after a Steam update).
