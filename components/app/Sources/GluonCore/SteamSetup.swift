import Foundation
import GluonKit

public enum InstallStep: Int, Comparable { case register = 2, enabler = 3, setDefault = 4
    public static func < (a: InstallStep, b: InstallStep) -> Bool { a.rawValue < b.rawValue } }

public struct SetupError: Error, CustomStringConvertible, Equatable {
    public let message: String
    public init(_ m: String) { message = m }
    public var description: String { message }
    /// macOS App Management refused to let a background process modify Steam.app.
    public var isPermissionDenied: Bool { message.contains("Operation not permitted") }
    /// Wraps any error; filesystem permission failures always contain "Operation not permitted" so the UI can point the
    /// user at System Settings > App Management.
    public init(wrapping error: Error) {
        if let s = error as? SetupError { self = s; return }
        let ns = error as NSError
        func denied(_ e: NSError) -> Bool {
            (e.domain == NSCocoaErrorDomain && (e.code == NSFileWriteNoPermissionError || e.code == NSFileReadNoPermissionError))
                || (e.domain == NSPOSIXErrorDomain && (e.code == Int(EPERM) || e.code == Int(EACCES)))
        }
        if denied(ns) || (ns.userInfo[NSUnderlyingErrorKey] as? NSError).map(denied) == true {
            self.init("Operation not permitted: \(ns.localizedDescription)")
        } else if let f = error as? SteamCompatMap.Failure { self.init(f.message) }
        else { self.init(ns.localizedDescription) }
    }
}

public struct CompatLaunchResult {
    public var launched: Bool
    public var mapping: SteamSetup.MapOutcome
    /// Why Gluon could not be put in place (registering the tool or copying the signatures failed). Steam was not opened.
    public var failure: String?
}

/// The one native component behind every way Gluon attaches itself to Steam (ADR 0022). Each public step is a small,
/// prompt-free, individually testable operation; the install/uninstall flows (SteamSetupFlows.swift: used by the app and by
/// the `gluon-setup` CLI) and the compat launch mode (`launchCompat`) are compositions of the same steps.
/// Nothing touches Steam.app except `installEnabler`/`uninstallEnabler`.
public struct SteamSetup {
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

    public init(runtime: URL, paths: Paths = Paths(), steamApp: String = "/Applications/Steam.app",
                dryRun: Bool = false, wine11Runtime: URL? = nil) {
        self.runtime = runtime; self.paths = paths; self.steamApp = steamApp; self.dryRun = dryRun; self.wine11Runtime = wine11Runtime
        codesign = { app in
            let r = try await ProcessRunner.run("/usr/bin/codesign", ["-f", "-s", "-", app], timeout: 120)
            if !r.ok { throw SetupError("codesign failed: \(r.output.trimmingCharacters(in: .whitespacesAndNewlines))") }
        }
        steamRunning = { SteamCompatMap.steamIsRunning() }
        openApp = { app, env in
            let r = try? await ProcessRunner.run("/usr/bin/open", ["-n", app] + env.sorted { $0.key < $1.key }.flatMap { ["--env", "\($0.key)=\($0.value)"] }, timeout: 15)
            return r?.ok ?? false
        }
        hardenedRuntime = { app in
            let r = try? await ProcessRunner.run("/usr/bin/codesign", ["-dv", app + "/Contents/MacOS/steam_osx"], timeout: 10)
            return r?.output.contains("(runtime)") ?? false
        }
    }

    // MARK: locations
    public var toolsDir: URL { paths.steamSupport.appendingPathComponent("compatibilitytools.d") }
    public var configFile: URL { paths.steamSupport.appendingPathComponent("config/config.vdf") }
    public var signaturesDestination: URL { paths.home.appendingPathComponent("Library/Application Support/notproton/signatures/macos.arm64") }
    var appURL: URL { URL(fileURLWithPath: steamApp) }
    public var plist: URL { appURL.appendingPathComponent("Contents/Info.plist") }
    public var plistBackup: URL { paths.appSupport.appendingPathComponent("Info.plist.before-gluon") }
    var legacyPlistBackup: URL { appURL.appendingPathComponent("Contents/Info.plist.before-gluon") }
    public var enablerDestination: URL { appURL.appendingPathComponent("Contents/MacOS/libgluon_enabler.dylib") }
    public var enablerSource: URL { runtime.appendingPathComponent("lib/libgluon_enabler.dylib") }
    public func link(_ id: String) -> URL { toolsDir.appendingPathComponent(id) }

    // MARK: step: register the tool (compatibilitytools.d link, legacy cleanup)
    /// `ln -sfn runtime compatibilitytools.d/<id>`, then drops the legacy link. Returns whether a legacy link was removed.
    @discardableResult
    public func registerTool(id: String = toolID, legacy: String = legacyToolID, target: URL? = nil) throws -> Bool {
        let fm = FileManager.default
        let dest = target ?? runtime
        do {
            try fm.createDirectory(at: toolsDir, withIntermediateDirectories: true)
            if FS.readlink(link(id).path) != dest.path {
                if FS.lexists(link(id).path) { try fm.removeItem(at: link(id)) }
                try fm.createSymbolicLink(atPath: link(id).path, withDestinationPath: dest.path)
            }
            if FS.isLink(link(legacy).path) { try fm.removeItem(at: link(legacy)); return true }
            return false
        } catch { throw SetupError(wrapping: error) }
    }

    @discardableResult
    public func registerWine11Tool() throws -> Bool {
        guard let d = wine11Runtime else { throw SetupError("no Wine 11 runtime") }
        return try registerTool(id: Self.wine11ToolID, legacy: Self.legacyWine11ToolID, target: d)
    }

    /// Removes the given tool links (only symlinks; whatever else sits there is left alone).
    public func removeToolLinks(_ ids: [String]) throws {
        do { for id in ids where FS.isLink(link(id).path) { try FileManager.default.removeItem(at: link(id)) } }
        catch { throw SetupError(wrapping: error) }
    }

    // MARK: step: enabler signature files
    public func copySignatures() throws {
        let fm = FileManager.default
        let src = runtime.appendingPathComponent("share/signatures/macos.arm64")
        guard FS.isDir(src.path) else { return }
        do {
            try fm.createDirectory(at: signaturesDestination, withIntermediateDirectories: true)
            for f in try fm.contentsOfDirectory(atPath: src.path).sorted() where f.hasSuffix(".json") {
                let d = signaturesDestination.appendingPathComponent(f)
                if FS.lexists(d.path) { try fm.removeItem(at: d) }
                try fm.copyItem(at: src.appendingPathComponent(f), to: d)
            }
        } catch { throw SetupError(wrapping: error) }
    }

    // MARK: step: install / uninstall the enabler in Steam.app (reversible)
    /// Backs up Info.plist, copies the enabler, sets LSEnvironment/DYLD_INSERT_LIBRARIES and ad-hoc re-signs Steam.app.
    public func installEnabler() async throws {
        let fm = FileManager.default
        do {
            try copySignatures()
            try fm.createDirectory(at: plistBackup.deletingLastPathComponent(), withIntermediateDirectories: true)
            if FS.lexists(legacyPlistBackup.path) {   // older installs kept the backup inside Steam.app
                if !FS.isFile(plistBackup.path) { try fm.moveItem(at: legacyPlistBackup, to: plistBackup) }
                else { try fm.removeItem(at: legacyPlistBackup) }
            }
            // The backup must be the Info.plist Steam currently ships. If the live plist carries no injection (first
            // install, or Steam updated itself and replaced it), it is pristine and replaces any older backup, so a later
            // uninstall never rolls Steam's Info.plist back to a previous version.
            if !Self.hasInjection(plist) || !FS.isFile(plistBackup.path) {
                if FS.lexists(plistBackup.path) { try fm.removeItem(at: plistBackup) }
                try fm.copyItem(at: plist, to: plistBackup)
            }
            if FS.lexists(enablerDestination.path) { try fm.removeItem(at: enablerDestination) }
            try fm.copyItem(at: enablerSource, to: enablerDestination)
            try Self.editLSEnvironment(plist) { $0["DYLD_INSERT_LIBRARIES"] = enablerDestination.path }
            try await codesign(steamApp)
        } catch { throw SetupError(wrapping: error) }
    }

    /// Restores Info.plist from the backup (or clears the injected variable), removes the enabler and re-signs Steam.app.
    public func uninstallEnabler() async throws {
        let fm = FileManager.default
        do {
            if FS.isFile(plistBackup.path) {
                if FS.lexists(plist.path) { try fm.removeItem(at: plist) }
                try fm.moveItem(at: plistBackup, to: plist)
            } else if Self.hasInjection(plist) {
                try? Self.editLSEnvironment(plist) { $0.removeValue(forKey: "DYLD_INSERT_LIBRARIES") }
            }
            if FS.lexists(enablerDestination.path) { try fm.removeItem(at: enablerDestination) }
            try await codesign(steamApp)
        } catch { throw SetupError(wrapping: error) }
    }

    /// Whether an Info.plist already injects Gluon's enabler (i.e. it is not the plist Steam shipped).
    static func hasInjection(_ url: URL) -> Bool {
        guard let d = try? Data(contentsOf: url),
              let root = try? PropertyListSerialization.propertyList(from: d, options: [], format: nil) as? [String: Any],
              let v = (root["LSEnvironment"] as? [String: Any])?["DYLD_INSERT_LIBRARIES"] as? String else { return false }
        return v.contains("libgluon_enabler.dylib")
    }

    /// Edits `LSEnvironment` of an Info.plist in place (same on-disk format; no PlistBuddy).
    static func editLSEnvironment(_ url: URL, _ change: (inout [String: Any]) -> Void) throws {
        let data = try Data(contentsOf: url)
        var fmt = PropertyListSerialization.PropertyListFormat.xml
        guard var root = try PropertyListSerialization.propertyList(from: data, options: [], format: &fmt) as? [String: Any] else {
            throw SetupError("\(url.path) is not a property list dictionary")
        }
        var env = root["LSEnvironment"] as? [String: Any] ?? [:]
        change(&env)
        root["LSEnvironment"] = env
        try PropertyListSerialization.data(fromPropertyList: root, format: fmt, options: 0).write(to: url)   // in place: keeps the inode
    }

    // MARK: step: config.vdf mapping
    public enum MapOutcome: Equatable {
        case skippedSteamRunning, skippedNoConfig, unchanged
        case failed(String)
        case changed(backup: String?, changes: [String])
    }

    /// Edits config.vdf with the launcher's native editor (`SteamCompatMap`): legacy ids -> new ids, optional global
    /// default, backup first. Skipped (not an error) while Steam runs; a missing config.vdf is `.skippedNoConfig`.
    public func applyMapping(setDefault: Bool, renames: [String: String]? = nil) throws -> MapOutcome {
        try editMapping(renames: renames ?? Self.legacyRenames, setDefault: setDefault ? Self.toolID : nil, unsetDefault: nil)
    }

    /// Turns "Gluon for every Windows game" on or off. On = `applyMapping(setDefault: true)`. Off removes only the global
    /// default ("0") and only when it points to Gluon: per-game choices and another tool's default are left as they are.
    public func setGlobalDefault(_ on: Bool) throws -> MapOutcome {
        on ? try applyMapping(setDefault: true)
           : try editMapping(renames: [:], setDefault: nil, unsetDefault: Self.toolID)
    }

    private func editMapping(renames: [String: String], setDefault: String?, unsetDefault: String?) throws -> MapOutcome {
        if steamRunning() { return .skippedSteamRunning }
        guard FS.isFile(configFile.path) else { return .skippedNoConfig }
        let o = SteamCompatMap.Options(config: configFile.path, backupDir: paths.backupsDir.path,
                                       renames: renames, setDefault: setDefault, unsetDefault: unsetDefault)
        do {
            let r = try SteamCompatMap.run(o, steamRunning: false)
            return r.changes.isEmpty ? .unchanged : .changed(backup: r.backup, changes: r.changes)
        } catch { throw SetupError(wrapping: error) }
    }

    /// Uninstall: clears Gluon's tool names from config.vdf (those games fall back to Steam's own choice).
    public func clearMapping() throws -> MapOutcome {
        try applyMapping(setDefault: false, renames: [Self.toolID: "", Self.wine11ToolID: ""])
    }

    // MARK: compat launch mode ("Open Steam without modifying it")
    /// Whether "try it without changing Steam" can work: dyld ignores DYLD_INSERT_LIBRARIES for a binary signed with the
    /// Hardened Runtime, which is how Steam ships. Only a Steam.app that Gluon re-signed (ad hoc, no runtime flag) accepts the
    /// injection, so a stock or freshly updated Steam.app cannot be tried out and must be installed into.
    public func canTryOut() async -> Bool { !(await hardenedRuntime(steamApp)) }

    /// Registers the tool, copies the enabler signatures, optionally makes Gluon the global default (config.vdf; only
    /// possible while Steam is closed, otherwise reported as `.skippedSteamRunning`) and starts Steam with the enabler
    /// injected via DYLD_INSERT_LIBRARIES. Steam.app is not modified. The caller closes Steam first (`SteamControl`).
    /// Does nothing (`launched == false`) when `canTryOut()` is false, or when registering the tool or copying the signatures
    /// fails (`failure` says why), instead of opening a Steam that ignores Gluon.
    public func launchCompat(setDefault: Bool) async -> CompatLaunchResult {
        var mapping = MapOutcome.unchanged
        guard FS.isFile(enablerSource.path), await canTryOut() else { return .init(launched: false, mapping: mapping) }
        if !dryRun {
            // Steam scans compatibilitytools.d at startup, so everything is in place before it starts.
            // A Steam that starts without them ignores Gluon, so a failure here stops the launch instead of being swallowed.
            do {
                try registerTool()
                try copySignatures()
            } catch { return .init(launched: false, mapping: mapping, failure: "\(error)") }
            do { mapping = try applyMapping(setDefault: setDefault) } catch { mapping = .failed("\(error)") }
        }
        if dryRun { return .init(launched: true, mapping: mapping) }
        let ok = await openApp(steamApp, ["DYLD_INSERT_LIBRARIES": enablerSource.path])
        return .init(launched: ok, mapping: mapping)
    }
}
