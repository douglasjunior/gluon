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
