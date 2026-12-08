/// How Gluon is attached to Steam: patched into Steam.app, or started on demand without modifying it.
public enum SteamMode: String, Codable {
    case installed, compatibility
}
