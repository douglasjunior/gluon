import Foundation
import GluonKit

public struct CompatLaunchResult {
    public var launched: Bool
    public var mapping: SteamSetup.MapOutcome
    /// Why Steam was not opened, when a setup step failed.
    public var failure: String?
}

/// The one native component behind every way Gluon attaches itself to Steam (ADR 0022). Each public step is a small,
/// prompt-free, individually testable operation; the install/uninstall flows (SetupFlow.swift: used by the app and by
/// the `gluon-setup` CLI) and the compat launch mode (`launchCompat`) are compositions of the same steps.
/// Nothing touches Steam.app except `installEnabler`/`uninstallEnabler` (SteamSetup+Enabler.swift).
/// The config.vdf step lives in SteamSetup+Mapping.swift.
public struct SteamSetup {
    public static let defaultSteamApp = "/Applications/Steam.app"
    public static let toolID = "gluon_proton"
    private static let launcherInTool = "gluon"
    private static let enablerInTool = "lib/libgluon_enabler.dylib"

    /// The tool to install: Gluon.app's `Contents/Resources/tool`, or a development build; nil for a copy of Gluon.app
    /// that holds none, which can still take Gluon out of Steam but not install it.
    public var toolSource: URL?
    public var paths: Paths
    public var steamApp: String
    public var dryRun: Bool
    /// `codesign -f -s - <app>`; injectable so tests never sign anything.
    public var codesign: (String) async throws -> Void
    /// Steam must not run while config.vdf is edited (it rewrites the file on exit).
    public var steamRunning: () -> Bool
    /// `open -n <app> --env ...`; injectable for tests.
    public var openApp: (_ app: String, _ env: [String: String]) async -> Bool
    public var hardenedRuntime: (String) async -> Bool
    /// Fetches Valve's legacycompat files (network); injectable so tests never reach Valve.
    public var fetchLegacyCompat: (_ onLine: @escaping (String) -> Void) async throws -> LegacyCompatFetcher.Outcome

    public init(toolSource: URL?, paths: Paths = Paths(), steamApp: String = SteamSetup.defaultSteamApp,
                dryRun: Bool = false) {
        self.toolSource = toolSource
        self.paths = paths
        self.steamApp = steamApp
        self.dryRun = dryRun
        codesign = { app in
            let result = try await ProcessRunner.run("/usr/bin/codesign", ["-f", "-s", "-", app], timeout: 120)
            if !result.ok {
                throw SetupError("codesign failed: \(result.output.trimmingCharacters(in: .whitespacesAndNewlines))")
            }
        }
        steamRunning = { SteamProcess.isRunning() }
        openApp = { app, env in
            let envArguments = env.sorted { $0.key < $1.key }.flatMap { ["--env", "\($0.key)=\($0.value)"] }
            let result = try? await ProcessRunner.run("/usr/bin/open", ["-n", app] + envArguments, timeout: 15)
            return result?.ok ?? false
        }
        fetchLegacyCompat = { onLine in try await LegacyCompatFetcher(paths: paths).run(onLine: onLine) }
        hardenedRuntime = { app in
            let result = try? await ProcessRunner.run("/usr/bin/codesign", ["-dv", app + "/Contents/MacOS/steam_osx"],
                                                      timeout: 10)
            return result?.output.contains("(runtime)") ?? false
        }
    }

    // MARK: Locations

    /// Steam's folder of compatibility tools, relative to its Application Support folder.
    public static let toolsFolder = "compatibilitytools.d"
    public var toolsDir: URL { paths.steamSupport.appendingPathComponent(Self.toolsFolder) }
    public var configFile: URL { paths.steamSupport.appendingPathComponent(SteamCompatMap.configPath) }
    /// The record of the Valve files the launcher placed in Steam libraries.
    public var legacyCompatPlacements: URL {
        URL(fileURLWithPath: LegacyCompat.placementsFile(appSupport: paths.appSupport.path))
    }
    public var anchorsDestination: URL { paths.installedAnchorsDir }
    var appURL: URL { URL(fileURLWithPath: steamApp) }
    public var plist: URL { appURL.appendingPathComponent("Contents/Info.plist") }
    public var plistBackup: URL { paths.appSupport.appendingPathComponent("Info.plist.before-gluon") }
    public var enablerDestination: URL { appURL.appendingPathComponent("Contents/MacOS/libgluon_enabler.dylib") }
    /// The enabler of the installed tool, which Steam loads.
    public var enablerSource: URL { paths.toolDir.appendingPathComponent(Self.enablerInTool) }
    public var toolLink: URL { toolsDir.appendingPathComponent(Self.toolID) }

    /// The tool source has the launcher Steam runs.
    public var toolSourceIsComplete: Bool {
        guard let launcher = toolSource?.appendingPathComponent(Self.launcherInTool) else { return false }
        return FileManager.default.isExecutableFile(atPath: launcher.path)
    }

    /// Why the tool cannot be installed, for the error of a step that needs it.
    var missingToolMessage: String {
        guard let toolSource else { return "this copy of Gluon holds no tool to install; download Gluon again" }
        return "no Gluon tool at \(toolSource.path) (its launcher, \(Self.launcherInTool), is missing)"
    }

    // MARK: Step: install the tool and register it (compatibilitytools.d link)

    /// Copies the tool source into `Paths.toolDir`, replacing the installed tool in one step (ADR 0057). Nothing to
    /// do when the source is the installed tool itself. Work folders an earlier install left behind go first.
    public func installTool() throws {
        guard let toolSource, toolSourceIsComplete else { throw SetupError(missingToolMessage) }
        let destination = paths.toolDir
        guard toolSource.resolvingSymlinksInPath() != destination.resolvingSymlinksInPath() else { return }
        let staged = paths.newToolWorkDir()
        defer { try? FileManager.default.removeItem(at: staged) }
        do {
            for stale in paths.toolWorkDirs() { try FileManager.default.removeItem(at: stale) }
            try FileManager.default.createDirectory(at: paths.appSupport, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: toolSource, to: staged)
        } catch { throw SetupError(wrapping: error) }
        try DirectoryReplacement.replace(destination, with: staged)
    }

    /// `ln -sfn <tool dir> compatibilitytools.d/gluon_proton`.
    public func registerTool() throws {
        let fileManager = FileManager.default
        let destination = paths.toolDir
        do {
            try fileManager.createDirectory(at: toolsDir, withIntermediateDirectories: true)
            if toolLink.symlinkDestination != destination.path {
                if toolLink.entryExists { try fileManager.removeItem(at: toolLink) }
                try fileManager.createSymbolicLink(atPath: toolLink.path, withDestinationPath: destination.path)
            }
        } catch { throw SetupError(wrapping: error) }
    }

    /// Removes the tool link when it is a symlink; whatever else sits there is left alone.
    public func removeToolLink() throws {
        do {
            if toolLink.isSymlink { try FileManager.default.removeItem(at: toolLink) }
        } catch { throw SetupError(wrapping: error) }
    }

    // MARK: Step: enabler anchor database

    /// Syncs the installed tool's anchor files into the folder the enabler reads.
    public func copyAnchors() throws {
        do {
            try AnchorSync.sync(from: Paths.anchorsDir(inTool: paths.toolDir), to: anchorsDestination)
        } catch { throw SetupError(wrapping: error) }
    }

    // MARK: Compat launch mode ("Open Steam without modifying it")

    /// Whether "try it without changing Steam" can work: dyld ignores DYLD_INSERT_LIBRARIES for a binary signed with
    /// the Hardened Runtime, which is how Steam ships. Only a Steam.app that Gluon re-signed (ad hoc, no runtime flag)
    /// accepts the injection, so a stock or freshly updated Steam.app cannot be tried out and must be installed into.
    public func canTryOut() async -> Bool { !(await hardenedRuntime(steamApp)) }

    /// Installs and registers the tool, copies the enabler anchors, optionally makes Gluon the global default (config.vdf; only
    /// possible while Steam is closed, otherwise reported as `.skippedSteamRunning`) and starts Steam with the enabler
    /// injected via DYLD_INSERT_LIBRARIES. Steam.app is not modified. The caller closes Steam first (`SteamControl`).
    /// Does nothing (`launched == false`) when `canTryOut()` is false, instead of opening a Steam that ignores Gluon.
    public func launchCompat(setDefault: Bool) async -> CompatLaunchResult {
        var mapping = MapOutcome.unchanged
        guard toolSource?.appendingPathComponent(Self.enablerInTool).isRegularFile == true, await canTryOut() else {
            return .init(launched: false, mapping: mapping)
        }
        if dryRun { return .init(launched: true, mapping: mapping) }
        // Steam scans compatibilitytools.d at startup, so everything is in place before it starts; without the tool
        // link or the anchors, Steam would open without Gluon.
        do {
            try installTool()
            try registerTool()
            try copyAnchors()
        } catch {
            return .init(launched: false, mapping: mapping, failure: "\(error)")
        }
        if setDefault {
            do { mapping = try applyMapping() } catch { mapping = .failed("\(error)") }
        }
        let launched = await openApp(steamApp, [Self.injectionVariable: enablerSource.path])
        return .init(launched: launched, mapping: mapping)
    }
}
