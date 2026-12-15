import Foundation

/// What a built runtime records about itself under `share/gluon/`, for the launcher and the app alike.
public struct RuntimeMarker: Equatable, Sendable {
    /// The runtime format this launcher and Gluon.app run: what they expect of a runtime's layout and contents. A
    /// published runtime carries the format it was built with (`runtimeFormat` in the runtime catalog, ADR 0057), and
    /// the app installs only runtimes of this format. It is the same number as `RUNTIME_FORMAT` in
    /// scripts/runtime-hash.sh, the shell side's owner; `scripts/lint.sh` checks that the two agree.
    public static let format = 4

    /// The files, relative to the runtime's root.
    static let variantFile = "share/gluon/variant"
    static let hashFile = "share/gluon/runtime-hash"

    public let variant: WineVariant
    /// The published content hash of a downloaded runtime; nil for one built locally, which records none.
    public let hash: String?

    public init(variant: WineVariant, hash: String? = nil) {
        self.variant = variant
        self.hash = hash
    }

    /// The marker of the runtime at `root`, or nil when `root` holds no runtime (no readable variant file, or one
    /// naming no known variant).
    public static func read(at root: String) -> RuntimeMarker? {
        guard let raw = contents(of: variantFile, in: root),
              let variant = WineVariant(rawValue: raw) else { return nil }
        return RuntimeMarker(variant: variant, hash: contents(of: hashFile, in: root))
    }

    /// The file's text without surrounding whitespace; nil when it is missing, unreadable or empty.
    private static func contents(of file: String, in root: String) -> String? {
        guard let bytes = FileSystem.readBytes(FileSystem.join(root, file)),
              let text = String(bytes: bytes, encoding: .utf8) else { return nil }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}
