import Foundation

public enum SteamStatusReader {
    public static func load(from url: URL) -> SteamCompatibilityStatus {
        guard let content = try? String(contentsOf: url, encoding: .utf8) else {
            return SteamCompatibilityStatus()
        }
        return SteamCompatibilityStatus.parse(content)
    }
}
