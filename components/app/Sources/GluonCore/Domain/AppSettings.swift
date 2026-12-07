/// Advanced toggles; persisted for the launcher to read later (`settings.json`).
public struct AppSettings: Codable, Equatable {
    public var overlayShim = true
    public var msync = true
    public var verboseLogging = false

    public init() {}
}
