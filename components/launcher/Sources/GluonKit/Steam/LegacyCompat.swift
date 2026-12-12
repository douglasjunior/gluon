import Foundation

/// Valve's `legacycompat` files: the Windows files games with Steam DRM load at start-up. Linux Steam fills a
/// `legacycompat` folder with them for Proton; macOS Steam has none, so setup fetches them from Valve into Gluon's
/// app-support folder (ADR 0039). SteamStub looks for `Steam.dll` only in the folders above the game's own, so the
/// launcher puts it at the root of the Steam library that holds the game, and records every file it wrote with the
/// hash of what it wrote, so that uninstalling removes exactly those files and only while they are still Gluon's.
/// Valve's `steamclient.dll` and `steamclient64.dll` go into the prefix's Steam folder, which `ActiveProcess` names;
/// Wine loads them as the native image lsteamclient runs behind (ADR 0040).
public enum LegacyCompat {
    /// The folder of the fetched files in Gluon's app-support folder.
    public static let appSupportFolder = "legacycompat"

    /// Where a fetched file is used.
    public enum Home: Equatable {
        /// The root of the Steam library that holds the game, an ancestor of the game's folder.
        case steamLibrary
        /// `C:\Program Files (x86)\Steam` of the prefix, the folder `SteamClientDll` and `SteamClientDll64` name.
        case prefixSteamFolder
    }

    /// A file taken from Valve's package, and where it ends up.
    public struct File: Equatable {
        public let name: String
        /// The member's path in Valve's `bins_misc_ubuntu12` zip.
        public let packageMember: String
        public let home: Home
    }

    /// The files taken from Valve's package, the only list of them. The overlay renderer is not here because the
    /// overlay is the macOS one, nor `SteamService.exe`, a Windows service Gluon has no use for.
    public static let files = [
        File(name: "Steam.dll", packageMember: "legacycompat/Steam.dll", home: .steamLibrary),
        File(name: "steamclient.dll", packageMember: "steamclient.dll", home: .prefixSteamFolder),
        File(name: "steamclient64.dll", packageMember: "steamclient64.dll", home: .prefixSteamFolder),
    ]

    /// The Steam folder inside a prefix, relative to it.
    static let prefixSteamFolder = "drive_c/Program Files (x86)/Steam"

    private static let placementsFileName = "legacycompat-placements.txt"

    public static func sourceDir(appSupport: String) -> String { FileSystem.join(appSupport, appSupportFolder) }

    /// The record of the files placed in Steam libraries: one `<sha256>\t<absolute path>` line each.
    public static func placementsFile(appSupport: String) -> String { FileSystem.join(appSupport, placementsFileName) }

    /// A file Gluon put in a Steam library and what it wrote there.
    struct Placed: Equatable {
        var path: String
        var sha256: String

        var line: String { sha256 + "\t" + path }

        init(path: String, sha256: String) {
            self.path = path
            self.sha256 = sha256
        }

        init?(line: Substring) {
            let parts = line.split(separator: "\t", maxSplits: 1)
            guard parts.count == 2 else { return nil }
            self.init(path: String(parts[1]), sha256: String(parts[0]))
        }
    }

    // MARK: Pure: where

    /// The Steam library root of a game folder `<library>/steamapps/common/<game>`: the folder that holds `steamapps`.
    static func libraryRoot(installPath: String) -> String? {
        let parts = installPath.split(separator: "/", omittingEmptySubsequences: true)
        guard let index = parts.indices.last(where: { parts[$0] == "steamapps" }),
              index + 1 < parts.count, parts[index + 1] == "common" else { return nil }
        return "/" + parts[..<index].joined(separator: "/")
    }

    // MARK: Record

    static func placed(appSupport: String) -> [Placed] {
        guard let bytes = FileSystem.readBytes(placementsFile(appSupport: appSupport)) else { return [] }
        return (String(bytes: bytes, encoding: .utf8) ?? "").split(separator: "\n").compactMap(Placed.init(line:))
    }

    /// The files placed so far.
    public static func placements(appSupport: String) -> [String] { placed(appSupport: appSupport).map(\.path) }

    private static func text(of records: [Placed]) -> String { records.map { $0.line + "\n" }.joined() }

    // MARK: Placing

    enum Placement: Equatable {
        /// Every file is in place, or none applies to this game.
        case complete
        /// A file could not be placed or recorded; the game may stop at its copy protection.
        case failed
    }

    /// Puts the fetched files at the root of the game's Steam library when one is missing, or differs and is one
    /// Gluon wrote earlier and nobody changed. A file that is already there and not Gluon's is left alone and not
    /// recorded. Nothing happens for a file that was not fetched or a game outside a `steamapps/common` folder.
    /// Placing is a convenience for the game, never a reason to stop the launch: a failure is a notice and `.failed`.
    static func place(appSupport: String, installPath: String, ops: Ops) -> Placement {
        guard let root = libraryRoot(installPath: installPath), FileSystem.isDir(root) else { return .complete }
        let names = files.filter { $0.home == .steamLibrary }.map(\.name)
        var records = placed(appSupport: appSupport)
        let before = records
        do {
            for name in names {
                try place(name, into: root, appSupport: appSupport, records: &records, ops: ops)
            }
            if records != before {
                try ops.createDirectories(appSupport)
                try ops.writeFile(placementsFile(appSupport: appSupport), text(of: records))
            }
            return .complete
        } catch {
            ops.notice("gluon: could not place \(names.joined(separator: ", ")) in \(root): \(error)\n")
            return .failed
        }
    }

    private static func place(_ name: String, into root: String, appSupport: String, records: inout [Placed],
                              ops: Ops) throws {
        let source = FileSystem.join(sourceDir(appSupport: appSupport), name)
        let destination = FileSystem.join(root, name)
        guard let wanted = Hashing.sha256Hex(file: source) else { return }
        let index = records.firstIndex { $0.path == destination }
        if FileSystem.entryExists(destination) {
            // Only a file Gluon wrote, still as it wrote it, is updated.
            guard let index, records[index].sha256 == Hashing.sha256Hex(file: destination),
                  records[index].sha256 != wanted else { return }
        }
        try ops.copyFile(source, destination)
        let entry = Placed(path: destination, sha256: wanted)
        if let index { records[index] = entry } else { records.append(entry) }
    }

    /// Copies Valve's steamclient DLLs into the prefix's Steam folder when they are missing or the fetched ones changed
    /// (a copy keeps its source's size and time). The prefix is Gluon's own, so nothing is recorded (ADR 0040). Like
    /// `place`, it never stops the launch: a failure is a notice and `.failed`, and the bridge then names
    /// `lsteamclient.dll` directly. Nothing happens for a file that was not fetched.
    static func placeInPrefix(appSupport: String, prefix: String, ops: Ops) -> Placement {
        let folder = FileSystem.join(prefix, prefixSteamFolder)
        let wanted = files.filter { $0.home == .prefixSteamFolder }
        do {
            for file in wanted {
                let source = FileSystem.join(sourceDir(appSupport: appSupport), file.name)
                let destination = FileSystem.join(folder, file.name)
                guard FileSystem.isFile(source), !isCopy(destination, of: source) else { continue }
                try ops.createDirectories(folder)
                try ops.copyFile(source, destination)
            }
            return .complete
        } catch {
            ops.notice("gluon: could not place \(wanted.map(\.name).joined(separator: ", ")) in \(folder): \(error)\n")
            return .failed
        }
    }

    private static func isCopy(_ destination: String, of source: String) -> Bool {
        FileSystem.isFile(destination) && FileSystem.size(destination) == FileSystem.size(source)
            && FileSystem.mtime(destination) == FileSystem.mtime(source)
    }

    // MARK: Removing

    public struct Removal: Equatable {
        /// Files deleted.
        public var removed: [String] = []
        /// Files left alone because their content is no longer what Gluon placed; they are forgotten.
        public var changed: [String] = []
        /// Files that could not be deleted; they stay in the record, so a later uninstall tries again.
        public var failed: [String] = []
    }

    /// Deletes the files Gluon placed that still hold what it placed, and updates the record: it keeps only the
    /// files that could not be deleted, and is removed when none is left. A file that is already gone is forgotten.
    /// It changes the disk directly: callers run it under `SetupFlow.perform`, which skips it in a dry run.
    @discardableResult
    public static func removePlacements(appSupport: String) -> Removal {
        var removal = Removal()
        var kept: [Placed] = []
        for entry in placed(appSupport: appSupport) where FileSystem.isFile(entry.path) {
            guard Hashing.sha256Hex(file: entry.path) == entry.sha256 else {
                removal.changed.append(entry.path)
                continue
            }
            if (try? FileSystem.unlink(entry.path)) != nil {
                removal.removed.append(entry.path)
            } else {
                removal.failed.append(entry.path)
                kept.append(entry)
            }
        }
        let record = placementsFile(appSupport: appSupport)
        if kept.isEmpty {
            try? FileSystem.unlink(record)
        } else {
            try? FileSystem.writeText(text(of: kept), to: record)
        }
        return removal
    }
}
