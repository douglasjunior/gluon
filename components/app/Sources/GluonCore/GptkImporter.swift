import Foundation
import GluonKit

public enum GptkError: Error, Equatable { case notDiskImage, notFound(String), noRuntimeFolder, notSignedByApple(String), failed(String) }

/// Port of `scripts/import-gptk.sh` (ADR 0022): imports the user's own Game Porting Toolkit runtime into
/// `<runtime>/lib/gptk` (repo layout) or, for a staged runtime (`share/gluon/staged`), into
/// `~/Library/Application Support/gluon/gptk` so the signed bundle is never modified. `GLUON_GPTK_DIR` overrides both.
public struct GptkImporter {
    public var runtime: URL
    public var paths: Paths
    /// Checks that native code really comes from Apple: `codesign --verify --strict -R="anchor apple"`. Apple signs
    /// D3DMetal.framework and libd3dshared.dylib with its own platform certificate, so a look-alike toolkit (renamed DMG,
    /// tampered download) is refused before anything is copied. Injectable so tests need no Apple-signed files.
    public var verifyAppleSigned: (URL) async -> Bool = { u in
        let r = try? await ProcessRunner.run("/usr/bin/codesign", ["--verify", "--strict", "-R=anchor apple", u.path], timeout: 120)
        return r?.ok ?? false
    }
    public init(runtime: URL, paths: Paths = Paths()) { self.runtime = runtime; self.paths = paths }

    /// Native code shipped in the toolkit folder: `*.framework` bundles (not descended into) and `*.dylib` / `*.so` files.
    static func nativeCode(in root: URL) -> [URL] {
        var out: [URL] = []
        func walk(_ u: URL) {
            for k in ((try? FileManager.default.contentsOfDirectory(atPath: u.path)) ?? []).sorted() {
                let c = u.appendingPathComponent(k)
                if k.hasSuffix(".framework") || ((k.hasSuffix(".dylib") || k.hasSuffix(".so")) && !FS.isDir(c.path)) { out.append(c) }
                else if FS.isDir(c.path), !FS.isLink(c.path) { walk(c) }
            }
        }
        walk(root)
        return out
    }

    public func isImported() -> Bool {
        let items = (try? FileManager.default.contentsOfDirectory(atPath: paths.gptkDir.path)) ?? []
        return !items.filter { !$0.hasPrefix(".") }.isEmpty
    }

    /// Where the toolkit goes (the script's `DEST`).
    public func destination(env: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let o = env["GLUON_GPTK_DIR"], !o.isEmpty { return URL(fileURLWithPath: o) }
        if FS.isFile(runtime.appendingPathComponent("share/gluon/staged").path) {
            return paths.home.appendingPathComponent("Library/Application Support/gluon/gptk")
        }
        return runtime.appendingPathComponent("lib/gptk")
    }

    /// True for the upstream Wine 11 variant, where D3DMetal does not work.
    public var isUpstreamVariant: Bool {
        (try? String(contentsOf: runtime.appendingPathComponent("share/gluon/variant"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) == "upstream"
    }

    /// Looks for a Game Porting Toolkit disk image in a folder (default ~/Downloads); newest name wins.
    public static func findDownloaded(in dir: URL) -> URL? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.filter { n in
            let l = n.lowercased()
            return l.hasSuffix(".dmg") && ((l.contains("game") && l.contains("porting")) || l.contains("gptk"))
        }.sorted().last.map { dir.appendingPathComponent($0) }
    }

    /// App entry point: a dropped file must be a disk image.
    public func importDMG(_ url: URL, onLine: (@Sendable (String) -> Void)? = nil) async throws {
        guard url.pathExtension.lowercased() == "dmg" else { throw GptkError.notDiskImage }
        try await importToolkit(from: url, onLine: onLine)
    }

    /// First directory below `root` (depth-first, name order, `root` itself included) whose path ends in `suffix`.
    static func findDir(in root: URL, suffix: String, maxDepth: Int) -> URL? {
        func walk(_ u: URL, _ depth: Int) -> URL? {
            if u.path.hasSuffix(suffix) { return u }
            guard depth < maxDepth else { return nil }
            let kids = ((try? FileManager.default.contentsOfDirectory(atPath: u.path)) ?? []).sorted()
            for k in kids {
                let c = u.appendingPathComponent(k)
                if FS.isDir(c.path), !FS.isLink(c.path), let f = walk(c, depth + 1) { return f }
            }
            return nil
        }
        return walk(root, 0)
    }

    static func findFile(in root: URL, matching: (String) -> Bool, maxDepth: Int) -> URL? {
        func walk(_ u: URL, _ depth: Int) -> URL? {
            let kids = ((try? FileManager.default.contentsOfDirectory(atPath: u.path)) ?? []).sorted()
            for k in kids {
                let c = u.appendingPathComponent(k)
                if matching(k) { return c }
                if depth + 1 < maxDepth, FS.isDir(c.path), !FS.isLink(c.path), let f = walk(c, depth + 1) { return f }
            }
            return nil
        }
        return walk(root, 0)
    }

    /// Imports a Game Porting Toolkit `.dmg` (nested "Evaluation environment" images are followed) or an extracted folder.
    public func importToolkit(from source: URL, onLine: (@Sendable (String) -> Void)? = nil) async throws {
        let fm = FileManager.default
        let log: (String) -> Void = { onLine?($0) }
        guard FS.lexists(source.path) else { throw GptkError.notFound(source.path) }
        if isUpstreamVariant {
            log("WARNING: \(runtime.path) is the upstream Wine 11 variant; D3DMetal is not supported there (see docs/STATUS.md).")
        }
        let dest = destination()
        var mounts: [URL] = []
        defer {
            for m in mounts.reversed() {
                let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil"); p.arguments = ["detach", "-quiet", m.path]
                try? p.run(); p.waitUntilExit()
                try? fm.removeItem(at: m)
            }
        }
        func mount(_ image: URL) async throws -> URL {
            let m = fm.temporaryDirectory.appendingPathComponent("gluon-gptk-" + UUID().uuidString)
            try fm.createDirectory(at: m, withIntermediateDirectories: true)
            mounts.append(m)
            let r = try await ProcessRunner.run("/usr/bin/hdiutil", ["attach", "-quiet", "-nobrowse", "-readonly", "-mountpoint", m.path, image.path], timeout: 600)
            if !r.ok { throw GptkError.failed(r.output.split(separator: "\n").last.map(String.init) ?? "hdiutil attach failed") }
            return m
        }

        var src = source
        if FS.isFile(source.path), source.pathExtension.lowercased() == "dmg" {
            src = try await mount(source)
            if let inner = Self.findFile(in: src, matching: { $0.contains("Evaluation") && $0.hasSuffix(".dmg") }, maxDepth: 2) {
                src = try await mount(inner)
            }
        }

        let redist = Self.findDir(in: src, suffix: "/redist/lib", maxDepth: 3)
        let ext = Self.findDir(in: src, suffix: "/lib/external", maxDepth: 4)
        guard redist != nil || ext != nil else { throw GptkError.noRuntimeFolder }

        // Only Apple's own D3DMetal is accepted: verify every native binary before copying (the source is a read-only mount
        // or the user's folder, verified in place).
        let from = redist ?? ext!
        let native = Self.nativeCode(in: from)
        guard native.contains(where: { $0.lastPathComponent == "D3DMetal.framework" }) else { throw GptkError.noRuntimeFolder }
        for n in native where !(await verifyAppleSigned(n)) { throw GptkError.notSignedByApple(n.lastPathComponent) }

        if FS.lexists(dest.path) { try fm.removeItem(at: dest) }
        let to = redist != nil ? dest : dest.appendingPathComponent("external")
        try fm.createDirectory(at: to, withIntermediateDirectories: true)
        let r = try await ProcessRunner.run("/usr/bin/ditto", [from.path, to.path], timeout: 900)
        if !r.ok { throw GptkError.failed(r.output.split(separator: "\n").last.map(String.init) ?? "ditto failed") }

        // Move Wine's own d3d12.dll out of lib/wine/ so WINEDLLPATH can select GPTK cleanly.
        for arch in ["x86_64-windows", "i386-windows"] {
            let dll = runtime.appendingPathComponent("lib/wine/\(arch)/d3d12.dll")
            if FS.isFile(dll.path) {
                let dir = runtime.appendingPathComponent("lib/wined3d/\(arch)")
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                let d = dir.appendingPathComponent("d3d12.dll")
                if FS.lexists(d.path) { try fm.removeItem(at: d) }
                try fm.moveItem(at: dll, to: d)
            }
        }
        log("Imported the Direct3D runtime from your toolkit into \(dest.path)")
        log("Select it with GLUON_D3D12=d3dmetal (default) or GLUON_D3D11=d3dmetal.")
    }

    public static let applePage = URL(string: "https://developer.apple.com/download/all/?q=game")!

    /// `import-gptk.sh --open`.
    public static func openDownloadPage(log: (String) -> Void, command: String = "./scripts/import-gptk.sh") async {
        _ = try? await ProcessRunner.run("/usr/bin/open", [applePage.absoluteString], timeout: 15)
        log("Opened Apple's download page. Which file to download:")
        log("  - Recommended (macOS 27+): Game Porting Toolkit 4.0 (e.g. 4.0 beta 3)")
        log("  - Stable fallback: Game Porting Toolkit 3.0")
        log("  - Pick the 'Evaluation environment for Windows games' .dmg (not Metal Shader Converter).")
        log("Then run:")
        log("  \(command) ~/Downloads/Game_Porting_Toolkit_*.dmg")
    }
}
