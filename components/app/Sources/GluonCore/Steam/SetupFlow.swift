import Foundation
import GluonKit

/// The install and uninstall flows: the `SteamSetup` steps in order, with their questions and log lines, shared by the
/// app and the `gluon-setup` CLI. The app keeps the `autoYes` default (its own UI is the consent); the CLI asks on the
/// terminal. With `setup.dryRun` every action is logged as "[dry-run] would …" instead of performed, and nothing is
/// asked.
public struct SetupFlow {
    public var setup: SteamSetup
    /// Installs runtimes from the catalog; injectable so tests need no network.
    public var runtimes: RuntimeInstaller
    /// `--yes`: every question is answered yes.
    public var autoYes: Bool
    public var confirm: (String) -> Bool
    /// Opens Apple's GPTK page (when the CLI install finds no toolkit).
    public var openGptkPage: () async -> Void

    public init(_ setup: SteamSetup, autoYes: Bool = true, confirm: @escaping (String) -> Bool = { _ in false },
                openGptkPage: @escaping () async -> Void = {},
                macOS: OperatingSystemVersion = SystemCheck.macOSVersion()) {
        self.setup = setup
        runtimes = RuntimeInstaller(paths: setup.paths)
        runtimes.macOS = macOS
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

    public func uninstall(onLine: ((String) -> Void)? = nil) async throws {
        let out = Output(log: { onLine?($0) })
        out.heading("Removing the Gluon tool link")
        try await perform("remove \(setup.toolLink.path)", out) {
            try setup.removeToolLink()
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
        var changed = false
        let ran = try await perform("restore \(setup.plist.path) and remove \(setup.enablerDestination.path)",
                                    out) {
            changed = try await setup.uninstallEnabler()
        }
        if ran {
            out.log(changed ? "   Restored Steam.app." : "   Steam.app has nothing of Gluon; it is left as it is.")
        }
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

    /// The setup step: Gluon works without the files, so being offline is reported and setup goes on.
    private func fetchLegacyCompatIfPossible(_ out: Output) async throws {
        do {
            try await fetchLegacyCompat(onLine: out.log)
        } catch {
            try Task.checkCancellation()
            out.log("   Could not get them: \(error). Games with Steam's original copy protection stay unplayable "
                + "until a later setup succeeds (gluon-setup fetch-legacycompat).")
        }
    }

    // MARK: Runtimes

    /// Gets the runtimes setup needs. Separate from `install` so the app can download before it quits Steam.
    public func provideRuntime(_ provision: RuntimeProvision,
                               onPhase: @escaping @Sendable (RuntimeInstallPhase) -> Void = { _ in },
                               onLine: ((String) -> Void)? = nil) async throws {
        let out = Output(log: { onLine?($0) })
        switch provision {
        case .download(let variant, let release):
            out.heading("Getting the \(variant.rawValue) runtime")
            try runtimes.requireSupported(variant)
            if RuntimeStatus.of(runtimes.store.installed(variant), release: release).isUpToDate {
                out.log("   It is installed and up to date.")
                return
            }
            let target = setup.paths.runtimeDir(variant).path
            try await perform("download \(release.url.absoluteString) (\(release.size / 1_000_000) MB) into \(target)",
                              out) {
                try await runtimes.install(variant, release: release, onPhase: onPhase)
            }
        case .link(let dirs):
            for (variant, dir) in dirs.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
                out.heading("Linking the \(variant.rawValue) runtime")
                try await perform("link \(setup.paths.runtimeDir(variant).path) to \(dir.path)", out) {
                    try runtimes.store.link(variant, to: dir)
                }
            }
        }
    }

    // MARK: Install

    /// Attaches Gluon to Steam with `defaultVariant` as the runtime of games that choose none. That runtime must be
    /// installed first (`provideRuntime`).
    public func install(defaultVariant: WineVariant, skipGptk: Bool = false, setDefault: Bool = false,
                        onStep: ((InstallStep) -> Void)? = nil, onLine: ((String) -> Void)? = nil) async throws {
        let out = Output(log: { onLine?($0) })
        guard setup.toolSourceIsComplete else { throw SetupError(setup.missingToolMessage) }
        try await prepareGames(defaultVariant, out, onStep)
        if !skipGptk { await checkGptk(out) }
        onStep?(.register)
        try await registerGluon(out)
        onStep?(.enabler)
        try await installEnabler(out)
        if setDefault {
            onStep?(.setDefault)
            try await applyGlobalDefault(out)
        }
    }

    // MARK: Try-out

    /// Sets Gluon up for a try-out, with `defaultVariant` as the runtime of games that choose none, and opens Steam
    /// with it. Like `install`, that runtime must be installed first (`provideRuntime`).
    public func tryOut(defaultVariant: WineVariant, setDefault: Bool, onStep: ((InstallStep) -> Void)? = nil,
                       onLine: ((String) -> Void)? = nil) async throws -> CompatLaunchResult {
        try await prepareGames(defaultVariant, Output(log: { onLine?($0) }), onStep)
        onStep?(.openSteam)
        return await openSteamWithGluon(setDefault: setDefault, onLine: onLine)
    }

    /// What games need in either setup, before Gluon is attached to Steam: the runtime of games that choose none, and
    /// Valve's legacycompat files (ADR 0039), which an uninstall removes.
    private func prepareGames(_ defaultVariant: WineVariant, _ out: Output,
                              _ onStep: ((InstallStep) -> Void)?) async throws {
        try requireInstalled(defaultVariant)
        try await resetRecordsOfAnotherBuild(out)
        try await saveDefaultVariant(defaultVariant, out)
        onStep?(.legacyCompat)
        try await fetchLegacyCompatIfPossible(out)
    }

    /// Opens Steam with Gluon without changing Steam.app (`SteamSetup.launchCompat`): the try-out's launch, from setup
    /// and from Home. Steam must be closed.
    public func openSteamWithGluon(setDefault: Bool, onLine: ((String) -> Void)? = nil) async -> CompatLaunchResult {
        let out = Output(log: { onLine?($0) })
        out.heading("Opening Steam with Gluon (Steam.app is not changed)")
        if setup.dryRun {
            out.log("[dry-run] would register Gluon, copy the anchors, update config.vdf and open Steam")
        }
        let result = await setup.launchCompat(setDefault: setDefault)
        if let failure = result.failure { out.log("   Steam setup: \(failure)") }
        if case .failed(let why) = result.mapping { out.log("   config.vdf: \(why)") }
        return result
    }

    private func requireInstalled(_ variant: WineVariant) throws {
        try runtimes.requireSupported(variant)
        guard setup.dryRun || runtimes.store.installed(variant) != nil else {
            throw SetupError("the \(variant.rawValue) runtime is not installed in "
                + setup.paths.runtimeDir(variant).path)
        }
    }

    /// Nothing is carried from one build to another: setting up over another build's install starts over (ADR 0077).
    private func resetRecordsOfAnotherBuild(_ out: Output) async throws {
        guard setup.needsSetupAgain() else { return }
        out.heading("Resetting what another version of Gluon saved")
        try await perform("remove " + setup.records.map(\.path).joined(separator: " and "), out) {
            try setup.removeRecords()
        }
    }

    private func saveDefaultVariant(_ variant: WineVariant, _ out: Output) async throws {
        out.heading("Choosing the runtime for games that have none of their own")
        try await perform("set defaultVariant to \(variant.rawValue) in \(setup.paths.settingsFile.path)", out) {
            var settings = GluonSettings.load(setup.paths)
            settings.defaultVariant = variant
            do { try settings.save(setup.paths) } catch { throw SetupError(wrapping: error) }
        }
    }

    private func checkGptk(_ out: Output) async {
        out.heading("Checking DirectX 12 (the Game Porting Toolkit)")
        if GptkImporter(paths: setup.paths).isImported() {
            out.log("   It is imported.")
            return
        }
        out.log("   It is not imported yet; most DirectX 12 games need it.")
        await perform("open Apple's Game Porting Toolkit download page", out) { await openGptkPage() }
    }

    private func registerGluon(_ out: Output) async throws {
        out.heading("Registering Gluon in Steam's compatibility tools")
        try await perform("copy \(setup.toolSource?.path ?? "-") to \(setup.paths.toolDir.path) and link "
                          + "\(setup.toolLink.path) to it", out) {
            try setup.installTool()
            try setup.registerTool()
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
