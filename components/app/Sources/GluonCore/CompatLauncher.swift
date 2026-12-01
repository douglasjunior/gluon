import Foundation

public struct CompatLaunchResult { public var launched: Bool; public var hardenedRuntime: Bool }

/// "Open Steam in compatibility mode": launches Steam with the enabler injected via DYLD_INSERT_LIBRARIES,
/// without modifying Steam.app (non-modifying injection).
/// Caveat: Steam.app uses the macOS Hardened Runtime, so dyld ignores DYLD_INSERT_LIBRARIES for it unless
/// Steam.app was re-signed by "Install into Steam". The result reports this so the UI can warn.
public struct CompatLauncher {
    public var runtime: URL
    public var paths: Paths
    public init(runtime: URL, paths: Paths = Paths()) { self.runtime = runtime; self.paths = paths }

    public var enabler: URL { runtime.appendingPathComponent("lib/libgluon_enabler.dylib") }

    public static func hasHardenedRuntime(steamApp: String) async -> Bool {
        let r = try? await ProcessRunner.run("/usr/bin/codesign", ["-dv", steamApp + "/Contents/MacOS/steam_osx"], timeout: 10)
        return r?.output.contains("(runtime)") ?? false
    }

    /// Links `compatibilitytools.d/gluon_proton` -> runtime (the same link install-steam.sh step 2 creates) and drops
    /// the legacy `gluon` link. The enabler only unlocks the Compatibility tab; Steam lists tools from this
    /// directory, so without the link the picker shows no Gluon entry. Lives in the user's Steam data, not Steam.app.
    @discardableResult
    public func registerTool() -> Bool {
        let fm = FileManager.default
        let dir = paths.steamSupport.appendingPathComponent("compatibilitytools.d")
        let link = dir.appendingPathComponent("gluon_proton")
        if (try? fm.destinationOfSymbolicLink(atPath: link.path)) == runtime.path { return true }
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            if (try? fm.attributesOfItem(atPath: link.path)) != nil { try fm.removeItem(at: link) }
            try fm.createSymbolicLink(atPath: link.path, withDestinationPath: runtime.path)
        } catch { return false }
        let legacy = dir.appendingPathComponent("gluon")
        if (try? fm.destinationOfSymbolicLink(atPath: legacy.path)) != nil { try? fm.removeItem(at: legacy) }
        return true
    }

    public func launch(steamApp: String, dryRun: Bool = false) async -> CompatLaunchResult {
        let hard = await Self.hasHardenedRuntime(steamApp: steamApp)
        guard FileManager.default.fileExists(atPath: enabler.path) else { return .init(launched: false, hardenedRuntime: hard) }
        // Steam scans compatibilitytools.d at startup, so register before launching.
        if !dryRun { registerTool() }
        // Copy the enabler's signature files where the enabler looks for them.
        let sigSrc = runtime.appendingPathComponent("share/signatures/macos.arm64")
        let sigDst = paths.home.appendingPathComponent("Library/Application Support/notproton/signatures/macos.arm64")
        if !dryRun, let files = try? FileManager.default.contentsOfDirectory(atPath: sigSrc.path) {
            try? FileManager.default.createDirectory(at: sigDst, withIntermediateDirectories: true)
            for f in files where f.hasSuffix(".json") {
                let d = sigDst.appendingPathComponent(f)
                try? FileManager.default.removeItem(at: d)
                try? FileManager.default.copyItem(at: sigSrc.appendingPathComponent(f), to: d)
            }
        }
        if dryRun { return .init(launched: true, hardenedRuntime: hard) }
        let r = try? await ProcessRunner.run("/usr/bin/open", ["-n", steamApp, "--env", "DYLD_INSERT_LIBRARIES=\(enabler.path)"], timeout: 15)
        return .init(launched: r?.ok ?? false, hardenedRuntime: hard)
    }
}
