import Foundation

/// The Steam client's version, for a problem report. Steam writes it to its logs at every start; its package manifests
/// can be of another build (ADR 0058). Never used to decide what Gluon does with a Steam build.
public enum SteamClientVersion {
    /// The version of the last start, or nil when the log has none, as right after Steam rotates it.
    public static func lastStarted(paths: Paths) -> String? {
        let log = paths.steamSupport.appendingPathComponent("logs/compat_log.txt")
        return (try? Data(contentsOf: log, options: .mappedIfSafe)).flatMap(parse)
    }

    /// Searches the bytes from the end: the log grows to megabytes and may hold broken characters.
    static func parse(_ log: Data) -> String? {
        guard let marker = log.range(of: Data("Client version: ".utf8), options: .backwards) else { return nil }
        let digits = log[marker.upperBound...].prefix { (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains($0) }
        return digits.isEmpty ? nil : String(bytes: digits, encoding: .utf8)
    }
}
