import Foundation

/// Valve's `legacycompat` files: the Windows files games with Steam DRM load at start-up. Linux Steam fills a
/// `legacycompat` folder with them for Proton; macOS Steam has none, so setup fetches them from Valve into Gluon's
/// app-support folder (ADR 0039). SteamStub looks for `Steam.dll` only in the folders above the game's own, so the
/// launcher puts it at the root of the Steam library that holds the game, and records every file it wrote so that
/// uninstalling removes exactly those. Valve's `steamclient.dll` and `steamclient64.dll` go into the prefix's Steam
/// folder, which `ActiveProcess` names; Wine loads them as the native image lsteamclient runs behind (ADR 0040).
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

    /// The list of files placed in Steam libraries, one absolute path per line, in Gluon's app-support folder.
    public static let placementsFileName = "legacycompat-placements.txt"

    public static func sourceDir(appSupport: String) -> String { FileSystem.join(appSupport, appSupportFolder) }

    static func placementsFile(appSupport: String) -> String { FileSystem.join(appSupport, placementsFileName) }

    // MARK: Pure: where

    /// The Steam library root of a game folder `<library>/steamapps/common/<game>`: the folder that holds `steamapps`.
    static func libraryRoot(installPath: String) -> String? {
        let parts = installPath.split(separator: "/", omittingEmptySubsequences: true)
        guard let index = parts.indices.last(where: { parts[$0] == "steamapps" }),
              index + 1 < parts.count, parts[index + 1] == "common" else { return nil }
        return "/" + parts[..<index].joined(separator: "/")
    }

    // MARK: Effects

    /// The files placed so far.
    public static func placements(appSupport: String) -> [String] {
        guard let bytes = FileSystem.readBytes(placementsFile(appSupport: appSupport)) else { return [] }
        return (String(bytes: bytes, encoding: .utf8) ?? "").split(separator: "\n").map(String.init)
    }

    /// Puts the fetched files at the root of the game's Steam library when one is missing, or differs and is one
    /// Gluon wrote earlier. A file that is already there and not Gluon's is left alone and not recorded. Nothing
    /// happens for a file that was not fetched or a game outside a `steamapps/common` folder.
    static func place(appSupport: String, installPath: String, ops: Ops) throws {
        guard let root = libraryRoot(installPath: installPath), FileSystem.isDir(root) else { return }
        var recorded = placements(appSupport: appSupport)
        let before = recorded
        for file in files where file.home == .steamLibrary {
            let source = FileSystem.join(sourceDir(appSupport: appSupport), file.name)
            let destination = FileSystem.join(root, file.name)
            guard FileSystem.isFile(source) else { continue }
            let ours = recorded.contains(destination)
            guard !FileSystem.entryExists(destination) || (ours && FileSystem.readBytes(destination)
                != FileSystem.readBytes(source)) else { continue }
            try ops.copyFile(source, destination)
            if !ours { recorded.append(destination) }
        }
        if recorded != before {
            try ops.createDirectories(appSupport)
            try ops.writeFile(placementsFile(appSupport: appSupport), recorded.joined(separator: "\n") + "\n")
        }
    }

    /// Copies Valve's steamclient DLLs into the prefix's Steam folder when they are missing or the fetched ones changed
    /// (a copy keeps its source's size and time). The prefix is Gluon's own, so nothing is recorded. Nothing happens
    /// for a file that was not fetched.
    static func placeInPrefix(appSupport: String, prefix: String, ops: Ops) throws {
        let folder = FileSystem.join(prefix, prefixSteamFolder)
        for file in files where file.home == .prefixSteamFolder {
            let source = FileSystem.join(sourceDir(appSupport: appSupport), file.name)
            let destination = FileSystem.join(folder, file.name)
            guard FileSystem.isFile(source), !isCopy(destination, of: source) else { continue }
            try ops.createDirectories(folder)
            try ops.copyFile(source, destination)
        }
    }

    private static func isCopy(_ destination: String, of source: String) -> Bool {
        FileSystem.isFile(destination) && FileSystem.size(destination) == FileSystem.size(source)
            && FileSystem.mtime(destination) == FileSystem.mtime(source)
    }

    /// Removes the files Gluon placed and the record of them; returns the files removed.
    @discardableResult
    public static func removePlacements(appSupport: String) -> [String] {
        let removed = placements(appSupport: appSupport).filter { path in
            FileSystem.isFile(path) && (try? FileSystem.unlink(path)) != nil
        }
        try? FileSystem.unlink(placementsFile(appSupport: appSupport))
        return removed
    }
}
