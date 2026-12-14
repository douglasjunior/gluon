import Foundation

/// The prefixes of one game, one per variant (ADR 0057). The active prefix (`compatdata/<appid>/pfx`, the folder Steam
/// Cloud maps) always belongs to the variant that runs: a prefix made by one variant does not run under the other.
/// `.gluon-variant` in a prefix names its variant, and a prefix without it is `cx` by definition. The prefixes of other
/// variants wait beside the active one as `pfx.<variant>`. Every change goes through `Ops`.
struct PrefixSlots {
    static let markerName = ".gluon-variant"

    /// The active prefix.
    let prefix: String
    let ops: Ops

    init(prefix: String, ops: Ops) {
        self.prefix = prefix.removingTrailing("/")
        self.ops = ops
    }

    /// The previous variant's prefix after `activate` parked it.
    struct Switch: Equatable {
        let from: WineVariant
        let parked: String
    }

    enum Failure: Error, CustomStringConvertible, Equatable {
        /// The marker names no variant Gluon knows.
        case unknownMarker(path: String, text: String)
        /// The active prefix cannot be parked: something already has its parked name.
        case slotTaken(String)

        var description: String {
            switch self {
            case .unknownMarker(let path, let text):
                return "\(path) names \"\(text)\", which is not a variant"
            case .slotTaken(let path):
                return "cannot park the prefix: \(path) already exists"
            }
        }
    }

    /// Where `variant`'s prefix waits while another variant's is active.
    func parked(_ variant: WineVariant) -> String { prefix + "." + variant.rawValue }

    /// The variant the prefix at `path` belongs to.
    static func variant(of path: String) throws -> WineVariant {
        let marker = FileSystem.join(path, markerName)
        guard let bytes = FileSystem.readBytes(marker) else { return .cx }
        let text = String(bytes: bytes, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let variant = WineVariant(rawValue: text) else { throw Failure.unknownMarker(path: marker, text: text) }
        return variant
    }

    // MARK: Before the prefix is set up

    /// Makes the active prefix `variant`'s: when it belongs to another variant it is parked, and `variant`'s parked
    /// prefix comes back, or a new one is started for Wine to fill. Returns the switch when one happened. Throws,
    /// before anything moves, when the active prefix cannot be parked or its marker is unreadable; a failed move
    /// leaves every prefix whole under one of its two names.
    func activate(_ variant: WineVariant) throws -> Switch? {
        guard FileSystem.isDir(prefix) else {
            try restoreOrStart(variant)
            return nil
        }
        let active = try Self.variant(of: prefix)
        guard active != variant else { return nil }
        let parkedActive = parked(active)
        guard !FileSystem.entryExists(parkedActive) else { throw Failure.slotTaken(parkedActive) }
        try ops.rename(prefix, parkedActive)
        try restoreOrStart(variant)
        ops.notice("gluon: the game runs on \(variant.rawValue); its \(active.rawValue) prefix is kept in "
                   + "\(parkedActive)\n")
        return Switch(from: active, parked: parkedActive)
    }

    private func restoreOrStart(_ variant: WineVariant) throws {
        if FileSystem.isDir(parked(variant)) {
            try ops.rename(parked(variant), prefix)
            return
        }
        try ops.createDirectories(prefix)
        try ops.writeFile(FileSystem.join(prefix, Self.markerName), variant.rawValue + "\n")
    }

    // MARK: After the profile layout

    /// Moves the user's data (`ProfileLayout.shellDirs`) from the parked prefix's profile into the active one with
    /// `mergeNewer`, so saves follow the game to the variant that runs and Steam Cloud finds them in `pfx`. A folder
    /// that is a link in the parked prefix is skipped: it points outside the prefix. A failure is a notice.
    func carryProfile(from change: Switch, layout: ProfileLayout) {
        let source = Self.steamuser(change.parked)
        let destination = Self.steamuser(prefix)
        guard FileSystem.isDir(source), FileSystem.isDir(destination) else { return }
        let trash = FileSystem.join(prefix, ProfileLayout.backupDirName, ops.stamp(), change.from.rawValue)
        for relative in ProfileLayout.shellDirs {
            let from = FileSystem.join(source, relative)
            guard FileSystem.isDir(from), !FileSystem.isLink(from) else { continue }
            let into = FileSystem.join(destination, relative)
            do {
                try ops.createDirectories(into)
                try layout.mergeNewer(from, into, FileSystem.join(trash, relative))
            } catch {
                ops.notice("gluon: could not move \(relative) from \(change.parked): \(error)\n")
            }
        }
    }

    /// The profile Steam Cloud follows (`ProfileLayout.ensureSteamuser`).
    private static func steamuser(_ prefix: String) -> String {
        FileSystem.join(prefix, "drive_c", "users", ProfileLayout.steamuserName)
    }
}
