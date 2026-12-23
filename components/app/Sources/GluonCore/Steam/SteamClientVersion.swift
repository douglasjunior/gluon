import Foundation

/// The version "About Steam" shows, for a problem report. Steam writes it to its logs every time it starts; its
/// package manifests can be of another build (ADR 0058). Never used to decide what Gluon does with a Steam build.
public enum SteamClientVersion {
    /// The version of the last start, or nil when the log has none, as right after Steam rotates it.
    public static func lastStarted(paths: Paths) -> String? {
        let log = paths.steamSupport.appendingPathComponent("logs/compat_log.txt")
        // Latin-1 decodes any byte, so a broken character elsewhere in the log cannot hide the version.
        return (try? String(contentsOf: log, encoding: .isoLatin1)).flatMap(parse)
    }

    static func parse(_ log: String) -> String? {
        guard let marker = log.range(of: "Client version: ", options: .backwards) else { return nil }
        let version = log[marker.upperBound...].prefix { $0.isASCII && $0.isNumber }
        return version.isEmpty ? nil : String(version)
    }
}
