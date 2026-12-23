# Maintaining enabler anchor files

`components/enabler/anchors/<build>.json` is the reference: the anchor file of the newest Steam build Gluon was tested
on, with the binary's arm64 `LC_UUID` as `steamclient_uuid`. The enabler tries it on whatever `steamclient.dylib` runs
([ADR 0075](../../../../docs/adr/0075-try-the-newest-tested-steam-build-on-any-steam.md)), so a Steam update breaks only the features
whose locators no longer find their code, or whose values no code confirms (step 5). Testing a new build replaces the
file.

## Procedure for a new Steam build

1. **Read the UUID and the build id label.** The UUID is the arm64 line of:

   ```bash
   dwarfdump --uuid \
     "$HOME/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamclient.dylib"
   ```

   The build id is the file's name and `steam_build`, a number: take it from the `"version"` of the manifest in
   `Steam.AppBundle/Steam/Contents/MacOS/package/` that Steam installed most recently (`ls -t`). Steam names the
   manifest after the package variant, so more than one can be there.

2. **Rename the anchor file** to `components/enabler/anchors/<new_build>.json` and set `"steam_build"` to
   `<new_build>` and `"steamclient_uuid"` to the arm64 UUID from step 1 (upper case, as `dwarfdump` prints it). The
   folder holds no file of an older build.

3. **Build and run `anchor_probe`** against the installed `steamclient.dylib` (it also probes `steamservice.dylib`
   next to it, for `ceg_servicecall`) and, for `webpatch`, the installed `steamui` directory:

   ```bash
   make -C components/enabler probe
   build/enabler/anchor_probe \
     "$HOME/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamclient.dylib" \
     "components/enabler/anchors/<new_build>.json" \
     "$HOME/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamui"
   ```

   The probe prints `steamclient_uuid: OK` first; on a mismatch it fails and prints the binary's UUID. Under "read from
   the code" it prints the values the locators took from the instructions: the compatibility manager's `flag_offset`;
   the `compat_webui` `tools_vec_offset`, `mappings_map_offset` and tool entry layout (`tool_entry_stride`,
   `tool_name_offset`, `tool_display_name_offset`), the request layout the dispatcher reads (`req_invalid_offset`,
   `msg_header_offset`, `hdr_target_name_offset`, `cpp_string_sso_flag_offset`) and the vector and map layouts their
   validators read (`tools_vec_elems_offset`, `tools_vec_count_offset`, `map_nodes_offset`, `map_count_offset`,
   `map_node_stride`, `map_node_val_offset`); the `ceg_extract` path, app id, GUID and flags offsets; and the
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
   | `req_msg_stack_size`, `msg_type_offset`, `hdr_eresult_offset`, `hdr_flags_*` | Size of Steam's protobuf message object, its message type, and the header's result and flag fields | `BDispatchMessage` and `CProtoBufMsg::BAsyncSend` | The compatibility picker never fills; a size too small corrupts the stack of the dispatch hook |
   | `msg_body_vec_bytes` | Size of the reply body vector object at `msg_body_vec_offset` | The reply constructor's stores that initialize the vector | The load check rejects the file, or replies arrive empty |
   | `map_node_key_offset`, `mapping_name_offset` | Key of a node of `m_mapAppMappings` and the tool name in a mapping | `InternalSpecifyCompatTool` and the lookups of the map | The picker does not show the tool a game uses |
   | `specify_priority` | Priority of a per-game choice (250; the global default has 75, as Steam's `compat_log.txt` prints for each mapping) | `InternalSpecifyCompatTool` | A choice made in the picker loses to the global default |
   | `vtable_*_slot` | Slots of the protobuf `MessageLite` vtable Steam calls on a notification | `ThreadedBroadcastNotification` | The picker does not refresh after a change; Steam may crash on the notification |
   | `ceg_servicecall.unverified_layout.result_failed` | The service-call result Steam for Linux returns when `steamservice.exe` fails (13); macOS has no such path to read it from | `steamservice.so` of Valve's `bins_ubuntu12` package, the compatibility-tool call path | A failed CEG service call is reported to Valve with the wrong result |

   For `native_build_check`, check what the hook assumes beyond what the locator proves ([ADR
   0064](../../../../docs/adr/0064-mac-builds-that-cannot-run-do-not-count-as-native.md)). The locator proves that every call or tail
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

   For `webpatch`, `anchor_probe` applies the enabler's own rules to every script under `steamui/` and prints
   `webpatch: OK` when each string in `webpatch.anchors` occurs in some script, preceded within `gate_scan_back`
   characters by a gate: `(0,<mod>.<fn>)()`, or `<fn>()` where the script imports `<fn>` (`import{..., <name> as
   <fn>,...}from"..."`). The scripts are named by content hash and change with every UI update, so no file name is
   recorded. A string that occurs without a gate in front is fine when another occurrence has one.

6. **Validate:** run `make -C components/enabler test`, `./scripts/lint.sh --strict`, and launch Steam in try-out mode
   confirming that the features report `"ok"` in `~/Library/Application Support/gluon/steam-status.jsonl`. `webpatch`
   may stay `"pending"` when Steam serves its UI from its cache and never opens the scripts; that is not a failure, and
   it turns `"ok"` on a start where Steam reads them (as after a Steam update).

## Automatic check

`.github/workflows/steam-client.yml` runs `scripts/check-steam-client.sh` once a day, and on demand from the Actions
tab ([ADR 0076](../../../../docs/adr/0076-check-new-steam-builds-daily.md)). It reads the public manifests of the stable and beta macOS
clients; a build without an anchor file is downloaded from Valve and probed with the values of the newest one. A
feature that is not found opens an issue. When everything is found and the build is newer than the newest anchor file,
it opens a pull request that replaces the anchor file: one commit adds the build's file and removes those of older
builds (step 2). Either one is only the probe's verdict: steps 5 and 6 are still to be done. A download or manifest the
script does not understand fails the run. A channel still on a build older than the anchor file, as the stable one is
after a beta build's file is merged, is downloaded and probed on every run until it catches up.

Each build is reported once: a pull request or issue with the `steam-client` label, open or closed, keeps the script
from opening another for it.

To see what it would open, on a Mac with the Xcode command line tools:

```bash
./scripts/check-steam-client.sh --dry-run
```

`--anchors-dir <dir>` compares with another folder of anchor files, such as a copy whose `steam_build` is older.

The repository setting **Settings > Actions > General > Allow GitHub Actions to create and approve pull requests** must
be on. GitHub holds the CI runs of a pull request opened by a workflow until someone with write access selects
**Approve workflows to run** on it. GitHub also disables the schedule of a public repository with no activity for 60
days.
