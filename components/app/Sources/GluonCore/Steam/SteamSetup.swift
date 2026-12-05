import Foundation
import GluonKit

public struct CompatLaunchResult {
    public var launched: Bool
    public var mapping: SteamSetup.MapOutcome
}

/// The one native component behind every way Gluon attaches itself to Steam (ADR 0022). Each public step is a small,
/// prompt-free, individually testable operation; the install/uninstall flows (SetupFlow.swift: used by the app and by
/// the `gluon-setup` CLI) and the compat launch mode (`launchCompat`) are compositions of the same steps.
/// Nothing touches Steam.app except `installEnabler`/`uninstallEnabler` (SteamSetup+Enabler.swift).
/// The config.vdf step lives in SteamSetup+Mapping.swift.
public struct SteamSetup {
    public static let defaultSteamApp = "/Applications/Steam.app"
    public static let toolID = "gluon_proton"
    public static let legacyToolID = "gluon"
    public static let wine11ToolID = "gluon_proton_wine11"
    public static let legacyWine11ToolID = "gluon-wine11"
    public static let legacyRenames = [legacyToolID: toolID, legacyWine11ToolID: wine11ToolID]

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
        steamRunning = { SteamCompatMap.steamIsRunning() }
        openApp = { app, env in
            let envArguments = env.sorted { $0.key < $1.key }.flatMap { ["--env", "\($0.key)=\($0.value)"] }
            let result = try? await ProcessRunner.run("/usr/bin/open", ["-n", app] + envArguments, timeout: 15)
            return result?.ok ?? false
        }
        hardenedRuntime = { app in
            let result = try? await ProcessRunner.run("/usr/bin/codesign", ["-dv", app + "/Contents/MacOS/steam_osx"],
                                                      timeout: 10)
            return result?.output.contains("(runtime)") ?? false
        }
    }

    // MARK: - Locations

    public var toolsDir: URL { paths.steamSupport.appendingPathComponent("compatibilitytools.d") }
    public var configFile: URL { paths.steamSupport.appendingPathComponent("config/config.vdf") }
    public var signaturesDestination: URL {
        paths.home.appendingPathComponent("Library/Application Support/notproton/signatures/macos.arm64")
    }
    var appURL: URL { URL(fileURLWithPath: steamApp) }
    public var plist: URL { appURL.appendingPathComponent("Contents/Info.plist") }
    public var plistBackup: URL { paths.appSupport.appendingPathComponent("Info.plist.before-gluon") }
    var legacyPlistBackup: URL { appURL.appendingPathComponent("Contents/Info.plist.before-gluon") }
    public var enablerDestination: URL { appURL.appendingPathComponent("Contents/MacOS/libgluon_enabler.dylib") }
    public var enablerSource: URL { runtime.appendingPathComponent("lib/libgluon_enabler.dylib") }
    public func link(_ id: String) -> URL { toolsDir.appendingPathComponent(id) }

    // MARK: - Step: register the tool (compatibilitytools.d link, legacy cleanup)

    /// `ln -sfn runtime compatibilitytools.d/<id>`, then drops the legacy link. Returns whether a legacy link was
    /// removed.
    @discardableResult
    public func registerTool(id: String = toolID, legacy: String = legacyToolID, target: URL? = nil) throws -> Bool {
        let fileManager = FileManager.default
        let destination = target ?? runtime
        do {
            try fileManager.createDirectory(at: toolsDir, withIntermediateDirectories: true)
            if FS.readlink(link(id).path) != destination.path {
                if FS.lexists(link(id).path) { try fileManager.removeItem(at: link(id)) }
                try fileManager.createSymbolicLink(atPath: link(id).path, withDestinationPath: destination.path)
            }
            if FS.isLink(link(legacy).path) {
                try fileManager.removeItem(at: link(legacy))
                return true
            }
            return false
        } catch { throw SetupError(wrapping: error) }
    }

    @discardableResult
    public func registerWine11Tool() throws -> Bool {
        guard let wine11 = wine11Runtime else { throw SetupError("no Wine 11 runtime") }
        return try registerTool(id: Self.wine11ToolID, legacy: Self.legacyWine11ToolID, target: wine11)
    }

    /// Removes the given tool links (only symlinks; whatever else sits there is left alone).
    public func removeToolLinks(_ ids: [String]) throws {
        do {
            for id in ids where FS.isLink(link(id).path) { try FileManager.default.removeItem(at: link(id)) }
        } catch { throw SetupError(wrapping: error) }
    }

    // MARK: - Step: enabler signature files

    public func copySignatures() throws {
        let fileManager = FileManager.default
        let source = runtime.appendingPathComponent("share/signatures/macos.arm64")
        guard FS.isDir(source.path) else { return }
        do {
            try fileManager.createDirectory(at: signaturesDestination, withIntermediateDirectories: true)
            let files = try fileManager.contentsOfDirectory(atPath: source.path).sorted()
            for file in files where file.hasSuffix(".json") {
                let destination = signaturesDestination.appendingPathComponent(file)
                if FS.lexists(destination.path) { try fileManager.removeItem(at: destination) }
                try fileManager.copyItem(at: source.appendingPathComponent(file), to: destination)
            }
        } catch { throw SetupError(wrapping: error) }
    }

    // MARK: - Compat launch mode ("Open Steam without modifying it")

    /// Whether "try it without changing Steam" can work: dyld ignores DYLD_INSERT_LIBRARIES for a binary signed with
    /// the
    /// Hardened Runtime, which is how Steam ships. Only a Steam.app that Gluon re-signed (ad hoc, no runtime flag)
    /// accepts
    /// the injection, so a stock or freshly updated Steam.app cannot be tried out and must be installed into.
    public func canTryOut() async -> Bool { !(await hardenedRuntime(steamApp)) }

    /// Registers the tool, copies the enabler signatures, optionally makes Gluon the global default (config.vdf; only
    /// possible while Steam is closed, otherwise reported as `.skippedSteamRunning`) and starts Steam with the enabler
    /// injected via DYLD_INSERT_LIBRARIES. Steam.app is not modified. The caller closes Steam first (`SteamControl`).
    /// Does nothing (`launched == false`) when `canTryOut()` is false, instead of opening a Steam that ignores Gluon.
    public func launchCompat(setDefault: Bool) async -> CompatLaunchResult {
        var mapping = MapOutcome.unchanged
        guard FS.isFile(enablerSource.path), await canTryOut() else { return .init(launched: false, mapping: mapping) }
        if !dryRun {
            // Steam scans compatibilitytools.d at startup, so everything is in place before it starts.
            _ = try? registerTool()
            try? copySignatures()
            do { mapping = try applyMapping(setDefault: setDefault) } catch { mapping = .failed("\(error)") }
        }
        if dryRun { return .init(launched: true, mapping: mapping) }
        let launched = await openApp(steamApp, [Self.injectionVariable: enablerSource.path])
        return .init(launched: launched, mapping: mapping)
    }
}
