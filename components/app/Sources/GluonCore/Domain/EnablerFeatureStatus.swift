public struct EnablerFeatureStatus: Equatable {
    public enum State: String, Decodable, Equatable {
        case ok
        case pending
        case failed
        case skipped
    }

    public var feature: EnablerFeature
    public var state: State
    public var detail: String

    public init(feature: EnablerFeature, state: State, detail: String) {
        self.feature = feature
        self.state = state
        self.detail = detail
    }
}
