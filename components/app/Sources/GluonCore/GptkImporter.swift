import Foundation

public enum GptkError: Error, Equatable { case notDiskImage, scriptMissing, failed(String) }

/// Wraps `runtime/scripts/import-gptk.sh`.
public struct GptkImporter {
    public var runtime: URL
    public var paths: Paths
    public init(runtime: URL, paths: Paths = Paths()) { self.runtime = runtime; self.paths = paths }

    public var script: URL { runtime.appendingPathComponent("scripts/import-gptk.sh") }

    public func isImported() -> Bool {
        let items = (try? FileManager.default.contentsOfDirectory(atPath: paths.gptkDir.path)) ?? []
        return !items.filter { !$0.hasPrefix(".") }.isEmpty
    }

    /// Looks for a Game Porting Toolkit disk image in a folder (default ~/Downloads); newest name wins.
    public static func findDownloaded(in dir: URL) -> URL? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.filter { n in
            let l = n.lowercased()
            return l.hasSuffix(".dmg") && ((l.contains("game") && l.contains("porting")) || l.contains("gptk"))
        }.sorted().last.map { dir.appendingPathComponent($0) }
    }

    public func importDMG(_ url: URL, onLine: (@Sendable (String) -> Void)? = nil) async throws {
        guard url.pathExtension.lowercased() == "dmg" else { throw GptkError.notDiskImage }
        guard FileManager.default.isExecutableFile(atPath: script.path) else { throw GptkError.scriptMissing }
        let r = try await ProcessRunner.run("/bin/bash", [script.path, "--dist", runtime.path, url.path],
                                            env: ["GLUON_GPTK_DIR": paths.gptkDir.path], timeout: 900, onLine: onLine)
        if !r.ok { throw GptkError.failed(r.output.split(separator: "\n").last.map(String.init) ?? "") }
    }

    public static let applePage = URL(string: "https://developer.apple.com/download/all/?q=game")!
}
