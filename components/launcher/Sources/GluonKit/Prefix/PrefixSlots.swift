import Foundation

/// The prefixes of one game, one per variant (ADR 0057), and the single owner of their names. The active prefix
/// (`compatdata/<appid>/pfx`, the folder Steam Cloud maps) always belongs to the variant that runs: a prefix made by
/// one variant does not run under the other.
/// `.gluon-variant` in a prefix names its variant; `cx` is the base variant, so a prefix without the marker is `cx`'s.
/// The prefixes of other variants wait beside the active one as `pfx.<variant>`. Every change goes through `Ops`, and
/// every step leaves each prefix whole under one name, so an interrupted launch is finished by the next one.
public struct PrefixSlots {
    private static let activeName = "pfx"
    static let driveCName = "drive_c"
    static let markerName = ".gluon-variant"
    static let bootMarkerName = ".gluon-booted"
    private static let wineStampName = ".update-timestamp"
    /// Written into the prefix that becomes active in place of another variant's, naming that variant: the user's data
    /// in its parked prefix still has to be carried over (`carryPending`). Removed once it has been.
    static let carryMarkerName = ".gluon-carry-from"

    /// The active prefix.
    let prefix: String
    let ops: Ops

    // MARK: Layout

    /// The active prefix of the game whose Steam data folder is `compatData`.
    public static func activePrefix(in compatData: String) -> String { FileSystem.join(compatData, activeName) }

    /// The `C:` drive of the prefix at `prefix`.
    public static func driveC(of prefix: String) -> String { FileSystem.join(prefix, driveCName) }

    static func dosDevices(of prefix: String) -> String { FileSystem.join(prefix, "dosdevices") }

    /// Every path a prefix of the game can be at in `compatData`, existing or not: the parked and staged ones, sorted,
    /// then the active one.
    public static func paths(in compatData: String) -> [String] {
        let active = activePrefix(in: compatData)
        let waiting = WineVariant.allCases.map { parked(active, $0) } + [staging(active)]
        return waiting.sorted() + [active]
    }

    private static func parked(_ active: String, _ variant: WineVariant) -> String { active + "." + variant.rawValue }

    private static func staging(_ active: String) -> String { active + ".new" }

    // MARK: Switching

    init(prefix: String, ops: Ops) {
        self.prefix = prefix.removingTrailing("/")
        self.ops = ops
    }

    enum Failure: Error, CustomStringConvertible, Equatable {
        /// The marker names no variant Gluon knows.
        case unknownMarker(path: String, text: String)
        /// The active prefix cannot be parked: something already has its parked name.
        case slotTaken(String)
        /// A run that may not switch prefixes found no active prefix of this variant.
        case notActive(WineVariant)

        var description: String {
            switch self {
            case .unknownMarker(let path, let text):
                return "\(path) names \"\(text)\", which is not a variant"
            case .slotTaken(let path):
                return "cannot park the prefix: \(path) already exists"
            case .notActive(let variant):
                return "the game's Windows is not set up for the \(variant.rawValue) runtime; start the game from "
                    + "Steam once, then open the program again"
            }
        }
    }

    /// Where `variant`'s prefix waits while another variant's is active.
    func parked(_ variant: WineVariant) -> String { Self.parked(prefix, variant) }

    /// Where a new prefix is put together, marked, before it becomes the active one.
    var staging: String { Self.staging(prefix) }

    /// The variant the prefix at `path` belongs to.
    static func variant(of path: String) throws -> WineVariant {
        let marker = FileSystem.join(path, markerName)
        guard let text = readMarker(marker) else { return .cx }
        guard let variant = WineVariant(rawValue: text) else { throw Failure.unknownMarker(path: marker, text: text) }
        return variant
    }

    /// A marker's text, trimmed; "" for one that is not UTF-8, which then names no variant.
    private static func readMarker(_ path: String) -> String? {
        guard let bytes = FileSystem.readBytes(path) else { return nil }
        return String(bytes: bytes, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    // MARK: Before the prefix is set up

    /// Makes the active prefix `variant`'s. When it belongs to another variant, the incoming prefix (`variant`'s parked
    /// one, or a new one marked in `staging` for Wine to fill) is marked to carry the user's data from the outgoing
    /// variant, then the active prefix is parked and the incoming one takes its name. Throws, before anything moves,
    /// when the active prefix cannot be parked or its marker is unreadable.
    func activate(_ variant: WineVariant) throws {
        guard FileSystem.isDir(prefix) else {
            try ops.rename(try incoming(variant, carryFrom: nil), prefix)
            return
        }
        let active = try Self.variant(of: prefix)
        guard active != variant else { return }
        let parkedActive = parked(active)
        guard !FileSystem.entryExists(parkedActive) else { throw Failure.slotTaken(parkedActive) }
        let next = try incoming(variant, carryFrom: active)
        try ops.rename(prefix, parkedActive)
        try ops.rename(next, prefix)
        ops.notice("gluon: the game runs on \(variant.rawValue); its \(active.rawValue) prefix is kept in "
                   + "\(parkedActive)\n")
    }

    /// The prefix that is to become `variant`'s active one, complete with its markers: its parked prefix, else
    /// `staging`, made or reused. `carryFrom` marks it to carry the user's data from that variant's parked prefix; a
    /// staged prefix keeps the mark a switch that stopped half-way gave it.
    private func incoming(_ variant: WineVariant, carryFrom: WineVariant?) throws -> String {
        let path: String
        if FileSystem.isDir(parked(variant)) {
            path = parked(variant)
        } else {
            path = staging
            try ops.createDirectories(staging)
            try ops.writeFile(FileSystem.join(staging, Self.markerName), variant.rawValue + "\n")
        }
        if let carryFrom {
            try ops.writeFile(FileSystem.join(path, Self.carryMarkerName), carryFrom.rawValue + "\n")
        }
        return path
    }

    private var bootMarker: String { FileSystem.join(prefix, Self.bootMarkerName) }

    var isBooted: Bool { FileSystem.isFile(bootMarker) }

    func markBooted() throws { try ops.writeFile(bootMarker, "") }

    /// Undoes what makes Wine skip steps of a first boot that was cut short. Wine writes its stamp before it installs
    /// Windows, and can skip the install while the stamp is there.
    func prepareForBoot() throws {
        let stamp = FileSystem.join(prefix, Self.wineStampName)
        if FileSystem.entryExists(stamp) { try ops.unlink(stamp) }
        try completeDefaultDriveLayout()
    }

    /// An existing dosdevices directory makes Wine skip creating its default drive layout.
    private func completeDefaultDriveLayout() throws {
        let drives = Self.dosDevices(of: prefix)
        guard FileSystem.isDir(drives) else { return }
        try ops.createDirectories(Self.driveC(of: prefix))
        for (name, target) in [("c:", "../" + Self.driveCName), ("z:", "/")] {
            let path = FileSystem.join(drives, name)
            if !FileSystem.entryExists(path) { try ops.symlink(target, path) }
        }
    }

    /// A run that may not switch prefixes needs this variant's active prefix.
    func requireActive(_ variant: WineVariant) throws {
        guard FileSystem.isDir(Self.driveC(of: prefix)), try Self.variant(of: prefix) == variant else {
            throw Failure.notActive(variant)
        }
    }

    // MARK: After the profile layout

    /// When the active prefix is marked to carry the user's data (`carryMarkerName`), moves that data
    /// (`ProfileLayout.shellDirs`) from the parked prefix's profile into the active one with `mergeNewer`, so saves
    /// follow the game to the variant that runs and Steam Cloud finds them in `pfx`. A folder that is a link in the
    /// parked prefix is skipped: it points outside the prefix. The marker is removed once every folder moved, or when
    /// the parked prefix has no profile to move; otherwise it stays and the next launch tries again, which
    /// `mergeNewer` makes safe. Each problem is a notice.
    func carryPending(layout: ProfileLayout) {
        let marker = FileSystem.join(prefix, Self.carryMarkerName)
        guard let text = Self.readMarker(marker) else { return }
        guard let from = WineVariant(rawValue: text) else {
            ops.notice("gluon: \(marker) names \"\(text)\", which is not a variant; nothing is carried\n")
            return dropCarryMarker(marker)
        }
        let source = ProfileLayout.steamuserDir(parked(from))
        let destination = ProfileLayout.steamuserDir(prefix)
        guard FileSystem.isDir(source) else {
            ops.notice("gluon: \(parked(from)) has no Windows profile, so no saves were moved from it\n")
            return dropCarryMarker(marker)
        }
        guard FileSystem.isDir(destination) else {
            ops.notice("gluon: the prefix has no Windows profile yet; saves in \(parked(from)) move on the next "
                       + "launch\n")
            return
        }
        let trash = FileSystem.join(prefix, ProfileLayout.backupDirName, ops.stamp(), from.rawValue)
        var carried = true
        for relative in ProfileLayout.shellDirs {
            let folder = FileSystem.join(source, relative)
            guard FileSystem.isDir(folder), !FileSystem.isLink(folder) else { continue }
            let into = FileSystem.join(destination, relative)
            do {
                try ops.createDirectories(into)
                try layout.mergeNewer(folder, into, FileSystem.join(trash, relative))
            } catch {
                ops.notice("gluon: could not move \(relative) from \(parked(from)): \(error)\n")
                carried = false
            }
        }
        if carried { dropCarryMarker(marker) }
    }

    private func dropCarryMarker(_ path: String) {
        do { try ops.unlink(path) } catch { ops.notice("gluon: could not remove \(path): \(error)\n") }
    }
}
