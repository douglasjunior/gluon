import Foundation
import GluonKit

/// The install and uninstall flows: the `SteamSetup` steps in order, with their questions and log lines, shared by the
/// app and the `gluon-setup` CLI. The app keeps the `autoYes` default (its own UI is the consent); the CLI asks on the
/// terminal. With `setup.dryRun` every action is logged as "[dry-run] would …" instead of performed, and nothing is
/// asked.
public struct SetupFlow {
    public var setup: SteamSetup
    /// `--yes`: every question is answered yes.
    public var autoYes: Bool
    public var confirm: (String) -> Bool
    /// Opens Apple's GPTK page (when the CLI install finds no toolkit).
    public var openGptkPage: () async -> Void

    public init(_ setup: SteamSetup, autoYes: Bool = true, confirm: @escaping (String) -> Bool = { _ in false },
                openGptkPage: @escaping () async -> Void = {}) {
        self.setup = setup
        self.autoYes = autoYes
        self.confirm = confirm
        self.openGptkPage = openGptkPage
    }

    /// A step's log: `heading` starts a step (`==> `), `log` adds a line under it.
    private struct Output {
        let log: (String) -> Void
        func heading(_ message: String) { log("==> " + message) }
    }

    /// The one place a dry run is decided: logs what `action` would do, or asks (unless `autoYes`) and performs it.
    /// Returns whether it was performed.
    @discardableResult
    private func perform(_ action: String, _ out: Output, _ body: () async throws -> Void) async rethrows -> Bool {
        if setup.dryRun {
            out.log("[dry-run] would \(action)")
            return false
        }
        guard autoYes || confirm("   \(action.prefix(1).uppercased() + action.dropFirst())?") else {
            out.log("   Skipped: \(action).")
            return false
        }
        try await body()
        return true
    }

    // MARK: Uninstall

    public func uninstallWine11(onLine: ((String) -> Void)? = nil) async throws {
        let out = Output(log: { onLine?($0) })
        let ids = [SteamSetup.wine11ToolID]
        out.heading("Removing the Gluon (Wine 11) tool link")
        guard ids.contains(where: { setup.link($0).isSymlink }) else {
            out.log("   Nothing to remove.")
            return
        }
        try await perform("remove \(setup.link(SteamSetup.wine11ToolID).path)", out) {
            try setup.removeToolLinks(ids)
        }
    }

    public func uninstall(onLine: ((String) -> Void)? = nil) async throws {
        let out = Output(log: { onLine?($0) })
        let ids = [SteamSetup.toolID, SteamSetup.wine11ToolID]
        out.heading("Removing the Gluon tool links")
        try await perform("remove the Gluon links from \(setup.toolsDir.path)", out) {
            try setup.removeToolLinks(ids)
        }
        out.heading("Removing the Valve files Gluon placed in your Steam libraries")
        let record = setup.legacyCompatPlacements.path
        await perform("remove the Valve files Gluon placed (listed in \(record))", out) {
            let removal = LegacyCompat.removePlacements(appSupport: setup.paths.appSupport.path)
            removal.removed.forEach { out.log("   Removed \($0)") }
            removal.changed.forEach { out.log("   Left \($0): it is no longer the file Gluon placed.") }
            removal.failed.forEach { out.log("   Could not remove \($0); a later uninstall tries again.") }
        }
        out.heading("Restoring Steam.app")
        let restored = try await perform("restore \(setup.plist.path) and remove \(setup.enablerDestination.path)",
                                         out) {
            try await setup.uninstallEnabler()
        }
        if restored { out.log("   Restored Steam.app.") }
        guard setup.configFile.isRegularFile else { return }
        out.heading("Clearing Gluon from config.vdf")
        if !setup.dryRun, setup.steamRunning() {
            out.log("   Steam is running, so config.vdf is left as it is; its Gluon entries name a removed tool.")
            return
        }
        await perform("clear the Gluon mappings in \(setup.configFile.path)", out) {
            // Not fatal: Steam.app is already restored, and the mappings only name a tool that is gone.
            do { Self.report(try setup.clearMapping(), out.log) } catch { out.log("   Could not edit it: \(error)") }
        }
    }

    // MARK: Valve's legacycompat files

    /// Fetches Valve's legacycompat files (ADR 0039); a failure is the caller's.
    public func fetchLegacyCompat(onLine: ((String) -> Void)? = nil) async throws {
        let out = Output(log: { onLine?($0) })
        out.heading("Getting Valve's compatibility files (for games with Steam's original copy protection)")
        try await perform("download Valve's compatibility files from \(ValveClient.cdn.absoluteString)", out) {
            _ = try await setup.fetchLegacyCompat(out.log)
        }
    }

    /// The install step: Gluon works without the files, so being offline is reported and setup goes on.
    private func fetchLegacyCompatIfPossible(_ out: Output) async throws {
        do {
            try await fetchLegacyCompat(onLine: out.log)
        } catch {
            try Task.checkCancellation()
            out.log("   Could not get them: \(error). Games with Steam's original copy protection stay unplayable "
                + "until a later setup succeeds (gluon-setup fetch-legacycompat).")
        }
    }

    // MARK: Install

    public func install(skipGptk: Bool = false, withWine11: Bool = false, setDefault: Bool = false,
                        onStep: ((InstallStep) -> Void)? = nil, onLine: ((String) -> Void)? = nil) async throws {
        let out = Output(log: { onLine?($0) })
        guard FileManager.default.isExecutableFile(atPath: setup.runtime.appendingPathComponent("gluon").path) else {
            throw SetupError("no Gluon runtime at \(setup.runtime.path) (its launcher, gluon, is missing)")
        }

        if !skipGptk { await checkGptk(out) }
        onStep?(.legacyCompat)
        try await fetchLegacyCompatIfPossible(out)
        onStep?(.register)
        try await registerGluon(out)
        if withWine11 { try await registerWine11(out) }
        onStep?(.enabler)
        try await installEnabler(out)
        if setDefault {
            onStep?(.setDefault)
            try await applyGlobalDefault(out)
        }
    }

    private func checkGptk(_ out: Output) async {
        out.heading("Checking DirectX 12 (the Game Porting Toolkit)")
        if GptkImporter(runtime: setup.runtime, paths: setup.paths).isImported() {
            out.log("   It is imported.")
            return
        }
        out.log("   It is not imported yet; most DirectX 12 games need it.")
        await perform("open Apple's Game Porting Toolkit download page", out) { await openGptkPage() }
    }

    private func registerGluon(_ out: Output) async throws {
        let target = setup.link(SteamSetup.toolID)
        out.heading("Registering Gluon in Steam's compatibility tools")
        try await perform("link \(target.path) to \(setup.runtime.path)", out) {
            try setup.registerTool()
        }
    }

    private func registerWine11(_ out: Output) async throws {
        out.heading("Registering Gluon (Wine 11)")
        guard let runtime = setup.wine11Runtime,
              FileManager.default.isExecutableFile(atPath: runtime.appendingPathComponent("gluon").path) else {
            out.log("   The Wine 11 runtime is not built; skipped.")
            return
        }
        try await perform("link \(setup.link(SteamSetup.wine11ToolID).path) to \(runtime.path)", out) {
            try setup.registerWine11Tool()
        }
    }

    private func installEnabler(_ out: Output) async throws {
        out.heading("Enabling Steam Play in Steam.app (reversible: its Info.plist is backed up)")
        let installed = try await perform("change \(setup.steamApp) (backup in \(setup.plistBackup.path))", out) {
            try await setup.installEnabler()
        }
        if installed { out.log("   Steam.app is ready.") }
    }

    private func applyGlobalDefault(_ out: Output) async throws {
        out.heading("Making Gluon the Steam Play default")
        if !setup.dryRun, setup.steamRunning() {
            out.log("   Steam is running; quit it and try again. Skipped.")
            return
        }
        try await perform("edit \(setup.configFile.path) (a backup is made first)", out) {
            let outcome = try setup.applyMapping()
            if outcome == .skippedNoConfig { throw SetupError("cannot read \(setup.configFile.path)") }
            Self.report(outcome, out.log)
        }
    }

    static func report(_ outcome: SteamSetup.MapOutcome, _ log: (String) -> Void) {
        switch outcome {
        case .unchanged:
            log("config.vdf: nothing to change")
        case .changed(let backup, let changes):
            log("config.vdf: backup \(backup ?? "-")")
            changes.forEach { log("  " + $0) }
        default:
            break
        }
    }
}
