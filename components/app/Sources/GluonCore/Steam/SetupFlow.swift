import Foundation
import GluonKit

/// The install / uninstall flows of `SteamSetup`: the same ordered steps the old install-steam.sh ran, with the
/// questions
/// it asked and the log lines it printed. The app keeps the `autoYes` default (its own UI is the consent); the
/// `gluon-setup` CLI asks on the terminal. `dryRun` on the `SteamSetup` only reports.
public struct SetupFlow {
    public var setup: SteamSetup
    /// `--yes`: every question is answered yes.
    public var autoYes: Bool
    public var confirm: (String) -> Bool
    /// Opens Apple's GPTK page (CLI step 1).
    public var openGptkPage: () async -> Void

    public init(_ setup: SteamSetup, autoYes: Bool = true, confirm: @escaping (String) -> Bool = { _ in false },
                openGptkPage: @escaping () async -> Void = {}) {
        self.setup = setup
        self.autoYes = autoYes
        self.confirm = confirm
        self.openGptkPage = openGptkPage
    }

    /// The two ways a step reports progress: a plain log line, or a `==> ` heading line.
    private struct Output {
        let log: (String) -> Void
        func say(_ message: String) { log("==> " + message) }
    }

    private func ask(_ prompt: String, _ out: Output) -> Bool {
        if setup.dryRun {
            out.log("[dry-run] would ask: \(prompt)")
            return false
        }
        return autoYes || confirm(prompt)
    }

    // MARK: - Uninstall Wine 11 (--uninstall-wine11)

    public func uninstallWine11(onLine: ((String) -> Void)? = nil) throws {
        let out = Output(log: { onLine?($0) })
        let tool = setup.link(SteamSetup.wine11ToolID)
        let legacy = setup.link(SteamSetup.legacyWine11ToolID)
        out.say("Removing the optional Gluon (Wine 11) tool link")
        if setup.dryRun {
            out.log("[dry-run] would remove symlink \(tool.path)")
            return
        }
        if (FS.isLink(tool.path) || FS.isLink(legacy.path))
            && ask("   Remove symlinks \(tool.path) and \(legacy.path) (whichever exist)?", out) {
            try setup.removeToolLinks([SteamSetup.wine11ToolID, SteamSetup.legacyWine11ToolID])
            out.say("   Removed the Wine 11 tool link(s) (dist/gluon-wine11 is untouched).")
        } else {
            out.say("   Nothing removed (no symlink at \(tool.path), or declined).")
        }
    }

    // MARK: - Uninstall (--uninstall-enabler)

    public func uninstall(onLine: ((String) -> Void)? = nil) async throws {
        let out = Output(log: { onLine?($0) })
        let ids = [SteamSetup.toolID, SteamSetup.legacyToolID, SteamSetup.wine11ToolID, SteamSetup.legacyWine11ToolID]
        out.say("Removing the Gluon tool links (new and legacy ids)")
        if setup.dryRun {
            let links = ids.map { setup.link($0).path }.joined(separator: ", ")
            out.log("[dry-run] would remove symlinks \(links) (those that exist)")
        } else if ask("   Remove the Gluon symlinks from compatibilitytools.d?", out) {
            try setup.removeToolLinks(ids)
        }
        out.say("Restoring Steam.app to its original state")
        if setup.dryRun {
            out.log("[dry-run] would restore \(setup.plistBackup.path) (or clear DYLD_INSERT_LIBRARIES), "
                + "remove \(setup.enablerDestination.path), re-sign \(setup.steamApp), "
                + "and clear gluon_proton from config.vdf")
            return
        }
        if ask("   Restore \(setup.plist.path) from backup and remove \(setup.enablerDestination.path)?", out) {
            try await setup.uninstallEnabler()
            out.say("   Restored Steam.app.")
        }
        if FS.isFile(setup.configFile.path), !setup.steamRunning() {
            out.say("Clearing Gluon mappings from config.vdf")
            if let outcome = try? setup.clearMapping() { Self.report(outcome, out.log) }   // best effort, as before
        }
    }

    // MARK: - Install

    public func install(skipGptk: Bool = false, withWine11: Bool = false, setDefault: Bool = false,
                        onStep: ((InstallStep) -> Void)? = nil, onLine: ((String) -> Void)? = nil) async throws {
        let out = Output(log: { onLine?($0) })
        guard FileManager.default.isExecutableFile(atPath: setup.runtime.appendingPathComponent("gluon").path) else {
            throw SetupError("\(setup.runtime.path)/gluon not found. Run ./scripts/build.sh first (or pass --runtime).")
        }

        if !skipGptk { await checkGptk(out) }
        onStep?(.register)
        try registerGluon(out)
        if withWine11 { try registerWine11(out) }
        onStep?(.enabler)
        try await installEnabler(out)
        if setDefault {
            onStep?(.setDefault)
            try applyGlobalDefault(out)
        }
    }

    /// Step 1: is the user's Game Porting Toolkit imported?
    private func checkGptk(_ out: Output) async {
        out.say("1. Check DirectX 12 (GPTK / D3DMetal)")
        if FS.isDir(setup.runtime.appendingPathComponent("lib/gptk").path)
            || GptkImporter(runtime: setup.runtime, paths: setup.paths).isImported() {
            out.say("   GPTK runtime is already imported.")
            return
        }
        out.say("   GPTK is NOT imported yet (required for most modern DirectX 12 games).")
        if ask("   Open Apple's Game Porting Toolkit download page in your browser now?", out) {
            await openGptkPage()
        } else {
            out.say("   You can import it anytime with: ./scripts/import-gptk.sh --open")
        }
    }

    /// Step 2: the compatibilitytools.d link.
    private func registerGluon(_ out: Output) throws {
        let target = setup.link(SteamSetup.toolID)
        out.say("2. Register Gluon in Steam compatibilitytools.d")
        out.say("   Link: \(target.path) -> \(setup.runtime.path)")
        if setup.dryRun {
            out.log("[dry-run] would run: mkdir -p \"\(setup.toolsDir.path)\" && "
                + "ln -sfn \"\(setup.runtime.path)\" \"\(target.path)\"")
        } else if ask("   Create/update symlink \(target.path)?", out) {
            let removedLegacy = try setup.registerTool()
            out.say("   Installed: \(target.path)")
            if removedLegacy {
                out.say("   Removed legacy link \(setup.link(SteamSetup.legacyToolID).path) "
                    + "(games mapped to the old id \"gluon\" must be re-selected, or remapped to gluon_proton).")
            }
        } else {
            out.say("   Skipped symlink creation.")
        }
    }

    /// Step 2b: the optional upstream Wine 11 variant.
    private func registerWine11(_ out: Output) throws {
        let target = setup.link(SteamSetup.wine11ToolID)
        out.say("2b. Register Gluon (Wine 11) in Steam compatibilitytools.d (optional upstream Wine 11 variant)")
        guard let runtime = setup.wine11Runtime,
              FileManager.default.isExecutableFile(atPath: runtime.appendingPathComponent("gluon").path) else {
            out.say("   dist/gluon-wine11 is not built; run ./scripts/build.sh --wine=upstream first. Skipping.")
            return
        }
        out.say("   Link: \(target.path) -> \(runtime.path)")
        if setup.dryRun {
            out.log("[dry-run] would run: mkdir -p \"\(setup.toolsDir.path)\" && "
                + "ln -sfn \"\(runtime.path)\" \"\(target.path)\"")
        } else if ask("   Create/update symlink \(target.path)?", out) {
            if try setup.registerWine11Tool() {
                out.say("   Removed legacy link \(setup.link(SteamSetup.legacyWine11ToolID).path)")
            }
            out.say("   Installed: \(target.path) (undo with: ./scripts/install-steam.sh --uninstall-wine11)")
        } else {
            out.say("   Skipped symlink creation.")
        }
    }

    /// Step 3: the reversible Steam Play enabler in Steam.app.
    private func installEnabler(_ out: Output) async throws {
        out.say("3. Enable Steam Play in Steam.app (reversible)")
        out.say("   Because Steam.app uses macOS Hardened Runtime, enabling the Compatibility tab requires")
        out.say("   backing up Info.plist, copying libgluon_enabler.dylib, setting LSEnvironment, and ad-hoc signing.")
        out.say("   (Alternatively, Gluon.app's Steam launch mode starts Steam without modifying Steam.app.)")
        if setup.dryRun {
            out.log("[dry-run] would copy signatures to \(setup.signaturesDestination.path)")
            out.log("[dry-run] would back up \(setup.plist.path) -> \(setup.plistBackup.path), "
                + "copy \(setup.enablerSource.path) -> \(setup.enablerDestination.path), "
                + "set DYLD_INSERT_LIBRARIES, and codesign -f -s - \(setup.steamApp)")
        } else if ask("   Install reversible Steam Play enabler into \(setup.steamApp)?", out) {
            try await setup.installEnabler()
            out.say("   Enabler installed and Steam.app re-signed. "
                + "(Undo anytime with: ./scripts/install-steam.sh --uninstall-enabler)")
        } else {
            out.say("   Skipped modifying Steam.app.")
        }
    }

    /// Step 4: Gluon as the Steam Play default, plus migration of legacy tool ids in config.vdf.
    private func applyGlobalDefault(_ out: Output) throws {
        out.say("4. Make Gluon the Steam Play default and migrate legacy tool ids in config.vdf")
        if setup.dryRun {
            out.log("[dry-run] would run: steam-compat-map --set-default gluon_proton "
                + "--rename gluon=gluon_proton --rename gluon-wine11=gluon_proton_wine11")
        } else if setup.steamRunning() {
            out.say("   Steam is running; quit it (Steam > Quit Steam), then re-run with --set-default. Skipped.")
        } else if ask("   Edit \(setup.configFile.path) (backup is made first)?", out) {
            let outcome = try setup.applyMapping(setDefault: true)
            if outcome == .skippedNoConfig {
                throw SetupError("steam-compat-map: cannot read \(setup.configFile.path)")
            }
            Self.report(outcome, out.log)
        } else {
            out.say("   Skipped config.vdf edit.")
        }
    }

    static func report(_ outcome: SteamSetup.MapOutcome, _ log: (String) -> Void) {
        switch outcome {
        case .unchanged:
            log("steam-compat-map: nothing to change")
        case .changed(let backup, let changes):
            log("steam-compat-map: backup \(backup ?? "-")")
            changes.forEach { log("  " + $0) }
        default:
            break
        }
    }
}
