import Foundation
import GluonKit

/// The install / uninstall flows of `SteamSetup`: the same ordered steps the old install-steam.sh ran, with the questions
/// it asked and the log lines it printed. The app passes `Prompts.yes` (its own UI is the consent); the `gluon-setup`
/// CLI asks on the terminal. `dryRun` on the `SteamSetup` only reports.
public struct SetupFlow {
    public var setup: SteamSetup
    /// `--yes`: every question is answered yes.
    public var autoYes: Bool
    public var confirm: (String) -> Bool
    /// Opens Apple's GPTK page (CLI step 1).
    public var openGptkPage: () async -> Void

    public init(_ setup: SteamSetup, autoYes: Bool = true, confirm: @escaping (String) -> Bool = { _ in false },
                openGptkPage: @escaping () async -> Void = {}) {
        self.setup = setup; self.autoYes = autoYes; self.confirm = confirm; self.openGptkPage = openGptkPage
    }

    private func ask(_ prompt: String, _ log: (String) -> Void) -> Bool {
        if setup.dryRun { log("[dry-run] would ask: \(prompt)"); return false }
        return autoYes || confirm(prompt)
    }

    // MARK: --uninstall-wine11
    public func uninstallWine11(onLine: ((String) -> Void)? = nil) throws {
        let log: (String) -> Void = { onLine?($0) }
        let t = setup.link(SteamSetup.wine11ToolID), l = setup.link(SteamSetup.legacyWine11ToolID)
        log("==> Removing the optional Gluon (Wine 11) tool link")
        if setup.dryRun { log("[dry-run] would remove symlink \(t.path)"); return }
        if (FS.isLink(t.path) || FS.isLink(l.path)) && ask("   Remove symlinks \(t.path) and \(l.path) (whichever exist)?", log) {
            try setup.removeToolLinks([SteamSetup.wine11ToolID, SteamSetup.legacyWine11ToolID])
            log("==>    Removed the Wine 11 tool link(s) (dist/gluon-wine11 is untouched).")
        } else {
            log("==>    Nothing removed (no symlink at \(t.path), or declined).")
        }
    }

    // MARK: --uninstall-enabler
    public func uninstall(onLine: ((String) -> Void)? = nil) async throws {
        let log: (String) -> Void = { onLine?($0) }
        let ids = [SteamSetup.toolID, SteamSetup.legacyToolID, SteamSetup.wine11ToolID, SteamSetup.legacyWine11ToolID]
        log("==> Removing the Gluon tool links (new and legacy ids)")
        if setup.dryRun {
            log("[dry-run] would remove symlinks \(ids.map { setup.link($0).path }.joined(separator: ", ")) (those that exist)")
        } else if ask("   Remove the Gluon symlinks from compatibilitytools.d?", log) {
            try setup.removeToolLinks(ids)
        }
        log("==> Restoring Steam.app to its original state")
        if setup.dryRun {
            log("[dry-run] would restore \(setup.plistBackup.path) (or clear DYLD_INSERT_LIBRARIES), remove \(setup.enablerDestination.path), re-sign \(setup.steamApp), and clear gluon_proton from config.vdf")
            return
        }
        if ask("   Restore \(setup.plist.path) from backup and remove \(setup.enablerDestination.path)?", log) {
            try await setup.uninstallEnabler()
            log("==>    Restored Steam.app.")
        }
        if FS.isFile(setup.configFile.path), !setup.steamRunning() {
            log("==> Clearing Gluon mappings from config.vdf")
            if let o = try? setup.clearMapping() { Self.log(o, log) }   // best effort, as before
        }
    }

    static func log(_ o: SteamSetup.MapOutcome, _ log: (String) -> Void) {
        switch o {
        case .unchanged: log("steam-compat-map: nothing to change")
        case .changed(let b, let c):
            log("steam-compat-map: backup \(b ?? "-")")
            c.forEach { log("  " + $0) }
        default: break
        }
    }

    // MARK: install
    public func install(skipGptk: Bool = false, withWine11: Bool = false, setDefault: Bool = false,
                        onStep: ((InstallStep) -> Void)? = nil, onLine: ((String) -> Void)? = nil) async throws {
        let log: (String) -> Void = { onLine?($0) }
        let say: (String) -> Void = { log("==> " + $0) }
        let s = setup, fm = FileManager.default
        guard fm.isExecutableFile(atPath: s.runtime.appendingPathComponent("gluon").path) else {
            throw SetupError("\(s.runtime.path)/gluon not found. Run ./scripts/build.sh first (or pass --runtime).")
        }

        if !skipGptk {
            say("1. Check DirectX 12 (GPTK / D3DMetal)")
            if FS.isDir(s.runtime.appendingPathComponent("lib/gptk").path) || GptkImporter(runtime: s.runtime, paths: s.paths).isImported() {
                say("   GPTK runtime is already imported.")
            } else {
                say("   GPTK is NOT imported yet (required for most modern DirectX 12 games).")
                if ask("   Open Apple's Game Porting Toolkit download page in your browser now?", log) { await openGptkPage() }
                else { say("   You can import it anytime with: ./scripts/import-gptk.sh --open") }
            }
        }

        let target = s.link(SteamSetup.toolID)
        onStep?(.register)
        say("2. Register Gluon in Steam compatibilitytools.d")
        say("   Link: \(target.path) -> \(s.runtime.path)")
        if s.dryRun {
            log("[dry-run] would run: mkdir -p \"\(s.toolsDir.path)\" && ln -sfn \"\(s.runtime.path)\" \"\(target.path)\"")
        } else if ask("   Create/update symlink \(target.path)?", log) {
            let removed = try s.registerTool()
            say("   Installed: \(target.path)")
            if removed { say("   Removed legacy link \(s.link(SteamSetup.legacyToolID).path) (games mapped to the old id \"gluon\" must be re-selected, or remapped to gluon_proton).") }
        } else {
            say("   Skipped symlink creation.")
        }

        if withWine11 {
            let t11 = s.link(SteamSetup.wine11ToolID)
            say("2b. Register Gluon (Wine 11) in Steam compatibilitytools.d (optional upstream Wine 11 variant)")
            if let d11 = s.wine11Runtime, fm.isExecutableFile(atPath: d11.appendingPathComponent("gluon").path) {
                say("   Link: \(t11.path) -> \(d11.path)")
                if s.dryRun {
                    log("[dry-run] would run: mkdir -p \"\(s.toolsDir.path)\" && ln -sfn \"\(d11.path)\" \"\(t11.path)\"")
                } else if ask("   Create/update symlink \(t11.path)?", log) {
                    if try s.registerWine11Tool() { say("   Removed legacy link \(s.link(SteamSetup.legacyWine11ToolID).path)") }
                    say("   Installed: \(t11.path) (undo with: ./scripts/install-steam.sh --uninstall-wine11)")
                } else {
                    say("   Skipped symlink creation.")
                }
            } else {
                say("   dist/gluon-wine11 is not built; run ./scripts/build.sh --wine=upstream first. Skipping.")
            }
        }

        onStep?(.enabler)
        say("3. Enable Steam Play in Steam.app (reversible)")
        say("   Because Steam.app uses macOS Hardened Runtime, enabling the Compatibility tab requires")
        say("   backing up Info.plist, copying libgluon_enabler.dylib, setting LSEnvironment, and ad-hoc signing.")
        say("   (Alternatively, Gluon.app's Steam launch mode starts Steam without modifying Steam.app.)")
        if s.dryRun {
            log("[dry-run] would copy signatures to \(s.signaturesDestination.path)")
            log("[dry-run] would back up \(s.plist.path) -> \(s.plistBackup.path), copy \(s.enablerSource.path) -> \(s.enablerDestination.path), set DYLD_INSERT_LIBRARIES, and codesign -f -s - \(s.steamApp)")
        } else if ask("   Install reversible Steam Play enabler into \(s.steamApp)?", log) {
            try await s.installEnabler()
            say("   Enabler installed and Steam.app re-signed. (Undo anytime with: ./scripts/install-steam.sh --uninstall-enabler)")
        } else {
            say("   Skipped modifying Steam.app.")
        }

        if setDefault {
            onStep?(.setDefault)
            say("4. Make Gluon the Steam Play default and migrate legacy tool ids in config.vdf")
            if s.dryRun {
                log("[dry-run] would run: steam-compat-map --set-default gluon_proton --rename gluon=gluon_proton --rename gluon-wine11=gluon_proton_wine11")
            } else if s.steamRunning() {
                say("   Steam is running; quit it (Steam > Quit Steam), then re-run with --set-default. Skipped.")
            } else if ask("   Edit \(s.configFile.path) (backup is made first)?", log) {
                let o = try s.applyMapping(setDefault: true)
                if o == .skippedNoConfig { throw SetupError("steam-compat-map: cannot read \(s.configFile.path)") }
                Self.log(o, log)
            } else {
                say("   Skipped config.vdf edit.")
            }
        }
    }
}
