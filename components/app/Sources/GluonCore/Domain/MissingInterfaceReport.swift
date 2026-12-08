public struct MissingInterfaceReport: Equatable, Hashable {
    /// nil when the game did not say which app it is.
    public var appID: String?
    public var interfaceName: String

    public init(appID: String?, interfaceName: String) {
        self.appID = appID
        self.interfaceName = interfaceName
    }
}
