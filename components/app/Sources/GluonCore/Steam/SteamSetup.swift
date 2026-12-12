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
    public static let wine11ToolID = "gluon_proton_wine11"

    public var runtime: URL
    public var paths: Paths
    public var steamApp: String
    public var dryRun: Bool
    /// Optional "Gluon (Wine 11)" runtime (dist/gluon-wine11).
    public var wine11Runtime: URL?
    /// `codesign -f -s - <app>`; injectable so tests never sign anything.
    public var codesign: (String) async throws -> Void
    /// Steam must not run while config.vdf is edited (it rewrites the file on exit).
    public var steamRunning: () -> Bool
    /// `open -n <app> --env ...`; injectable for tests.
    public var openApp: (_ app: String, _ env: [String: String]) async -> Bool
    public var hardenedRuntime: (String) async -> Bool
    /// Fetches Valve's legacycompat files (network); injectable so tests never reach Valve.
    public var fetchLegacyCompat: (_ onLine: @escaping (String) -> Void) async throws -> LegacyCompatFetcher.Outcome

    public init(runtime: URL, paths: Paths = Paths(), steamApp: String = SteamSetup.defaultSteamApp,
                dryRun: Bool = false, wine11Runtime: URL? = nil) {
        self.runtime = runtime
        self.paths = paths
        self.steamApp = steamApp
        self.dryRun = dryRun
        self.wine11Runtime = wine11Runtime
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
    public var enablerSource: URL { runtime.appendingPathComponent("lib/libgluon_enabler.dylib") }
    public func link(_ id: String) -> URL { toolsDir.appendingPathComponent(id) }

    // MARK: Step: register the tool (compatibilitytools.d link)

    /// `ln -sfn runtime compatibilitytools.d/<id>`.
    public func registerTool(id: String = toolID, target: URL? = nil) throws {
        let fileManager = FileManager.default
        let destination = target ?? runtime
        do {
            try fileManager.createDirectory(at: toolsDir, withIntermediateDirectories: true)
            if link(id).symlinkDestination != destination.path {
                if link(id).entryExists { try fileManager.removeItem(at: link(id)) }
                try fileManager.createSymbolicLink(atPath: link(id).path, withDestinationPath: destination.path)
            }
        } catch { throw SetupError(wrapping: error) }
    }

    public func registerWine11Tool() throws {
        guard let wine11 = wine11Runtime else { throw SetupError("no Wine 11 runtime") }
        try registerTool(id: Self.wine11ToolID, target: wine11)
    }

    /// Removes the given tool links (only symlinks; whatever else sits there is left alone).
    public func removeToolLinks(_ ids: [String]) throws {
        do {
            for id in ids where link(id).isSymlink { try FileManager.default.removeItem(at: link(id)) }
        } catch { throw SetupError(wrapping: error) }
    }

    // MARK: Step: enabler anchor database

    public func copyAnchors() throws {
        let source = Paths.runtimeAnchorsDir(runtime)
        do {
            try AnchorSync.sync(from: source, to: anchorsDestination)
        } catch { throw SetupError(wrapping: error) }
    }

    // MARK: Compat launch mode ("Open Steam without modifying it")

    /// Whether "try it without changing Steam" can work: dyld ignores DYLD_INSERT_LIBRARIES for a binary signed with
    /// the Hardened Runtime, which is how Steam ships. Only a Steam.app that Gluon re-signed (ad hoc, no runtime flag)
    /// accepts the injection, so a stock or freshly updated Steam.app cannot be tried out and must be installed into.
    public func canTryOut() async -> Bool { !(await hardenedRuntime(steamApp)) }

    /// Registers the tool, copies the enabler anchors, optionally makes Gluon the global default (config.vdf; only
    /// possible while Steam is closed, otherwise reported as `.skippedSteamRunning`) and starts Steam with the enabler
    /// injected via DYLD_INSERT_LIBRARIES. Steam.app is not modified. The caller closes Steam first (`SteamControl`).
    /// Does nothing (`launched == false`) when `canTryOut()` is false, instead of opening a Steam that ignores Gluon.
    public func launchCompat(setDefault: Bool) async -> CompatLaunchResult {
        var mapping = MapOutcome.unchanged
        guard enablerSource.isRegularFile, await canTryOut() else {
            return .init(launched: false, mapping: mapping)
        }
        if dryRun { return .init(launched: true, mapping: mapping) }
        // Steam scans compatibilitytools.d at startup, so everything is in place before it starts; without the tool
        // link or the anchors, Steam would open without Gluon.
        do {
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
