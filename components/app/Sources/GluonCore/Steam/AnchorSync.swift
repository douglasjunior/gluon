import CryptoKit
import Foundation
import GluonKit

public enum AnchorSync {
    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func latestValidatedBuild(in anchorsDir: URL) -> String? {
        guard FileSystem.isDir(anchorsDir.path),
              let entries = try? FileManager.default.contentsOfDirectory(atPath: anchorsDir.path) else {
            return nil
        }
        let builds = entries
            .filter { $0.hasSuffix(".json") && $0 != AnchorManifest.filename }
            .map { String($0.dropLast(5)) }
            .filter { !$0.isEmpty && $0.allSatisfy(\.isNumber) }
            .sorted { lhs, rhs in
                (UInt64(lhs) ?? 0) < (UInt64(rhs) ?? 0)
            }
        return builds.last
    }

    public static func sync(from source: URL, to destination: URL) throws {
        guard FileSystem.isDir(source.path) else { return }
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)

        let manifestURL = destination.appendingPathComponent(AnchorManifest.filename)
        let existingManifest = (try? Data(contentsOf: manifestURL))
            .flatMap { try? JSONDecoder().decode(AnchorManifest.self, from: $0) } ?? AnchorManifest()

        let sourceFiles = try fileManager.contentsOfDirectory(atPath: source.path)
            .filter { $0.hasSuffix(".json") && $0 != AnchorManifest.filename }
        var sourceHashes: [String: String] = [:]
        for file in sourceFiles {
            let data = try Data(contentsOf: source.appendingPathComponent(file))
            sourceHashes[file] = sha256Hex(data)
        }

        var destinationHashes: [String: String?] = [:]
        for file in existingManifest.files.keys where sourceHashes[file] == nil {
            let staleURL = destination.appendingPathComponent(file)
            if FileSystem.isFile(staleURL.path), let data = try? Data(contentsOf: staleURL) {
                destinationHashes[file] = sha256Hex(data)
            } else {
                destinationHashes[file] = nil
            }
        }

        let plan = AnchorSyncPlanner.plan(
            sourceHashes: sourceHashes,
            existingManifest: existingManifest,
            destinationHashes: destinationHashes
        )
        for file in plan.removeStale {
            try? fileManager.removeItem(at: destination.appendingPathComponent(file))
        }
        for file in plan.copyFromSource {
            let srcURL = source.appendingPathComponent(file)
            let dstURL = destination.appendingPathComponent(file)
            if FileSystem.lexists(dstURL.path) { try fileManager.removeItem(at: dstURL) }
            try fileManager.copyItem(at: srcURL, to: dstURL)
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let encoded = try encoder.encode(plan.nextManifest)
        try encoded.write(to: manifestURL)
    }
}
