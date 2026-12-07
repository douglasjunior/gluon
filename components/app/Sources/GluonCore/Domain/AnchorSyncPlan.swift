import Foundation

public struct AnchorSyncPlan: Equatable {
    public var removeStale: [String]
    public var copyFromSource: [String]
    public var nextManifest: AnchorManifest

    public init(removeStale: [String] = [], copyFromSource: [String] = [],
                nextManifest: AnchorManifest = AnchorManifest()) {
        self.removeStale = removeStale
        self.copyFromSource = copyFromSource
        self.nextManifest = nextManifest
    }
}

public enum AnchorSyncPlanner {
    public static func plan(sourceHashes: [String: String], existingManifest: AnchorManifest,
                            destinationHashes: [String: String?]) -> AnchorSyncPlan {
        var managed = existingManifest.files
        var removeStale: [String] = []

        for (file, expectedHash) in managed where sourceHashes[file] == nil {
            if let existingHash = destinationHashes[file] ?? nil {
                if existingHash == expectedHash {
                    removeStale.append(file)
                    managed.removeValue(forKey: file)
                }
            } else {
                managed.removeValue(forKey: file)
            }
        }

        let copyFromSource = sourceHashes.keys.sorted()
        for file in copyFromSource {
            if let hash = sourceHashes[file] {
                managed[file] = hash
            }
        }

        return AnchorSyncPlan(
            removeStale: removeStale.sorted(),
            copyFromSource: copyFromSource,
            nextManifest: AnchorManifest(files: managed)
        )
    }
}
