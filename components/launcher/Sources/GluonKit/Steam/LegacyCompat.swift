import Foundation

/// Valve's `legacycompat` files: the Windows files games with the original SteamStub DRM load at start-up. Linux Steam
/// fills a `legacycompat` folder with them for Proton; macOS Steam has none, so setup fetches them from Valve into
/// Gluon's app-support folder (ADR 0039). SteamStub looks for `Steam.dll` only in the folders above the game's own,
/// so the launcher puts it at the root of the Steam library that holds the game, and records every file it wrote so
/// that uninstalling removes exactly those.
public enum LegacyCompat {
    /// The folder of the fetched files in Gluon's app-support folder.
    public static let appSupportFolder = "legacycompat"

    /// The files taken from Valve's `legacycompat` folder, the only list of them. `steamclient*.dll` are not here
    /// because Gluon's `lsteamclient` takes their place, nor the overlay renderer, because the overlay is the macOS one.
    public static let files = ["Steam.dll"]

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
        for name in files {
            let source = FileSystem.join(sourceDir(appSupport: appSupport), name)
            let destination = FileSystem.join(root, name)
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
