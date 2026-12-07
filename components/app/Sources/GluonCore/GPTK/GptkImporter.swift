import Foundation
import GluonKit

public enum GptkError: Error, Equatable {
    case notDiskImage
    case notFound(String)
    case noRuntimeFolder
    case notSignedByApple(String)
    case failed(String)
}

/// Imports the user's own Game Porting Toolkit runtime into `<runtime>/lib/gptk` (repo layout) or, for a staged
/// runtime (`share/gluon/staged`), into `~/Library/Application Support/gluon/gptk` so the signed bundle is never
/// modified. `GLUON_GPTK_DIR` overrides both (ADR 0022).
public struct GptkImporter {
    public static let applePage = URL(string: "https://developer.apple.com/download/all/?q=game")!

    private static let windowsArchitectures = ["x86_64-windows", "i386-windows"]

    public var runtime: URL
    public var paths: Paths
    /// Checks that native code really comes from Apple: `codesign --verify --strict -R="anchor apple"`. Apple signs
    /// D3DMetal.framework and libd3dshared.dylib with its own platform certificate, so a look-alike toolkit (renamed
    /// DMG, tampered download) is refused before anything is copied. Injectable so tests need no Apple-signed files.
    public var verifyAppleSigned: (URL) async -> Bool = { url in
        let result = try? await ProcessRunner.run("/usr/bin/codesign",
                                                  ["--verify", "--strict", "-R=anchor apple", url.path], timeout: 120)
        return result?.ok ?? false
    }

    public init(runtime: URL, paths: Paths = Paths()) {
        self.runtime = runtime
        self.paths = paths
    }

    // MARK: Queries

    public func isImported() -> Bool {
        let items = (try? FileManager.default.contentsOfDirectory(atPath: paths.gptkDir.path)) ?? []
        return items.contains { !$0.hasPrefix(".") }
    }

    /// Where the toolkit goes.
    public func destination(env: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let override = env[AppEnvKey.gptkDir], !override.isEmpty { return URL(fileURLWithPath: override) }
        if FileSystem.isFile(runtime.appendingPathComponent("share/gluon/staged").path) {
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
        return names.filter { name in
            let lower = name.lowercased()
            return lower.hasSuffix(".dmg")
                && ((lower.contains("game") && lower.contains("porting")) || lower.contains("gptk"))
        }.sorted().last.map { dir.appendingPathComponent($0) }
    }

    // MARK: Import

    /// App entry point: a dropped file must be a disk image.
    public func importDMG(_ url: URL, onLine: (@Sendable (String) -> Void)? = nil) async throws {
        guard url.pathExtension.lowercased() == "dmg" else { throw GptkError.notDiskImage }
        try await importToolkit(from: url, onLine: onLine)
    }

    /// Imports a Game Porting Toolkit `.dmg` (nested "Evaluation environment" images are followed) or an extracted
    /// folder.
    public func importToolkit(from source: URL, onLine: (@Sendable (String) -> Void)? = nil) async throws {
        let log: (String) -> Void = { onLine?($0) }
        guard FileSystem.lexists(source.path) else { throw GptkError.notFound(source.path) }
        if isUpstreamVariant {
            log("WARNING: \(runtime.path) is the upstream Wine 11 variant; D3DMetal is not supported there "
                + "(see docs/STATUS.md).")
        }
        let dest = destination()
        let mounts = DiskImageMounts()
        defer { mounts.detachAll() }

        let root = try await resolveSourceRoot(source, mounts: mounts)
        let toolkit = try locateToolkitRuntime(in: root)
        try await verifyNativeCode(in: toolkit.folder)
        try await copy(toolkit, to: dest)
        try relocateWineD3D12()
        log("Imported the Direct3D runtime from your toolkit into \(dest.path)")
        log("Select it with GLUON_D3D12=d3dmetal (default) or GLUON_D3D11=d3dmetal.")
    }

    /// The folder to search: the source itself, or, for a `.dmg`, its mount (plus the nested evaluation image).
    private func resolveSourceRoot(_ source: URL, mounts: DiskImageMounts) async throws -> URL {
        guard FileSystem.isFile(source.path), source.pathExtension.lowercased() == "dmg" else { return source }
        var root = try await mounts.attach(source)
        if let inner = Self.findFile(in: root, matching: { $0.contains("Evaluation") && $0.hasSuffix(".dmg") },
                                     maxDepth: 2) {
            root = try await mounts.attach(inner)
        }
        return root
    }

    /// The toolkit's `redist/lib` (imported as is) or `lib/external` (imported below `external`).
    private struct ToolkitRuntime {
        let folder: URL
        let isRedist: Bool
    }

    private func locateToolkitRuntime(in root: URL) throws -> ToolkitRuntime {
        let redist = Self.findDir(in: root, suffix: "/redist/lib", maxDepth: 3)
        let external = Self.findDir(in: root, suffix: "/lib/external", maxDepth: 4)
        if let redist { return ToolkitRuntime(folder: redist, isRedist: true) }
        if let external { return ToolkitRuntime(folder: external, isRedist: false) }
        throw GptkError.noRuntimeFolder
    }

    /// Only Apple's own D3DMetal is accepted: verify every native binary before copying (the source is a read-only
    /// mount or the user's folder, verified in place).
    private func verifyNativeCode(in folder: URL) async throws {
        let native = Self.nativeCode(in: folder)
        guard native.contains(where: { $0.lastPathComponent == "D3DMetal.framework" }) else {
            throw GptkError.noRuntimeFolder
        }
        for item in native where !(await verifyAppleSigned(item)) {
            throw GptkError.notSignedByApple(item.lastPathComponent)
        }
    }

    private func copy(_ toolkit: ToolkitRuntime, to dest: URL) async throws {
        let fileManager = FileManager.default
        if FileSystem.lexists(dest.path) { try fileManager.removeItem(at: dest) }
        let target = toolkit.isRedist ? dest : dest.appendingPathComponent("external")
        try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
        let result = try await ProcessRunner.run("/usr/bin/ditto", [toolkit.folder.path, target.path], timeout: 900)
        if !result.ok { throw GptkError.failed(Self.lastLine(of: result.output) ?? "ditto failed") }
    }

    /// Move Wine's own d3d12.dll out of lib/wine/ so WINEDLLPATH can select GPTK cleanly.
    private func relocateWineD3D12() throws {
        let fileManager = FileManager.default
        for architecture in Self.windowsArchitectures {
            let dll = runtime.appendingPathComponent("lib/wine/\(architecture)/d3d12.dll")
            guard FileSystem.isFile(dll.path) else { continue }
            let dir = runtime.appendingPathComponent("lib/wined3d/\(architecture)")
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            let moved = dir.appendingPathComponent("d3d12.dll")
            if FileSystem.lexists(moved.path) { try fileManager.removeItem(at: moved) }
            try fileManager.moveItem(at: dll, to: moved)
        }
    }

    fileprivate static func lastLine(of output: String) -> String? {
        output.split(separator: "\n").last.map(String.init)
    }

    // MARK: Folder search

    /// Native code shipped in the toolkit folder: `*.framework` bundles (not descended into) and `*.dylib` / `*.so`
    /// files.
    static func nativeCode(in root: URL) -> [URL] {
        var found: [URL] = []
        func walk(_ dir: URL) {
            for name in ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted() {
                let child = dir.appendingPathComponent(name)
                let isLibrary = (name.hasSuffix(".dylib") || name.hasSuffix(".so")) && !FileSystem.isDir(child.path)
                if name.hasSuffix(".framework") || isLibrary {
                    found.append(child)
                } else if FileSystem.isDir(child.path), !FileSystem.isLink(child.path) {
                    walk(child)
                }
            }
        }
        walk(root)
        return found
    }

    /// First directory below `root` (depth-first, name order, `root` itself included) whose path ends in `suffix`.
    static func findDir(in root: URL, suffix: String, maxDepth: Int) -> URL? {
        func walk(_ dir: URL, _ depth: Int) -> URL? {
            if dir.path.hasSuffix(suffix) { return dir }
            guard depth < maxDepth else { return nil }
            let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted()
            for name in names {
                let child = dir.appendingPathComponent(name)
                if FileSystem.isDir(child.path), !FileSystem.isLink(child.path),
                   let found = walk(child, depth + 1) {
                    return found
                }
            }
            return nil
        }
        return walk(root, 0)
    }

    static func findFile(in root: URL, matching: (String) -> Bool, maxDepth: Int) -> URL? {
        func walk(_ dir: URL, _ depth: Int) -> URL? {
            let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted()
            for name in names {
                let child = dir.appendingPathComponent(name)
                if matching(name) { return child }
                if depth + 1 < maxDepth, FileSystem.isDir(child.path), !FileSystem.isLink(child.path),
                   let found = walk(child, depth + 1) { return found }
            }
            return nil
        }
        return walk(root, 0)
    }

    // MARK: Download page

    /// Opens Apple's download page and logs which file to download.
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

/// Disk images attached for one import. They are detached (newest first) and their mount points removed afterwards.
private final class DiskImageMounts {
    private var mountPoints: [URL] = []

    func attach(_ image: URL) async throws -> URL {
        let fileManager = FileManager.default
        let mountPoint = fileManager.temporaryDirectory.appendingPathComponent("gluon-gptk-" + UUID().uuidString)
        try fileManager.createDirectory(at: mountPoint, withIntermediateDirectories: true)
        mountPoints.append(mountPoint)
        let result = try await ProcessRunner.run(
            "/usr/bin/hdiutil",
            ["attach", "-quiet", "-nobrowse", "-readonly", "-mountpoint", mountPoint.path, image.path],
            timeout: 600)
        if !result.ok { throw GptkError.failed(GptkImporter.lastLine(of: result.output) ?? "hdiutil attach failed") }
        return mountPoint
    }

    func detachAll() {
        for mountPoint in mountPoints.reversed() {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            process.arguments = ["detach", "-quiet", mountPoint.path]
            try? process.run()
            process.waitUntilExit()
            try? FileManager.default.removeItem(at: mountPoint)
        }
    }
}
