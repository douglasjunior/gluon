public struct MissingInterfaceReport: Equatable, Hashable {
    public var appID: String
    public var interfaceName: String

    public init(appID: String, interfaceName: String) {
        self.appID = appID
        self.interfaceName = interfaceName
    }
}
