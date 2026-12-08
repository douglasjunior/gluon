import Foundation

/// Everything that moves an installation made by an older Gluon to the current layout:
/// - tool ids `gluon` and `gluon-wine11`, from source builds before 0.1.0;
/// - the Info.plist backup kept inside Steam.app, up to 0.1.4;
/// - the signature files of the earlier enabler, which Gluon copied up to 0.1.7.
/// The steps run on install and on try-out. In 0.3.0 delete this file and its uses: registerTool's legacy link
/// (and its Bool result), SetupFlow's legacy ids and messages, applyMapping's renames, and the calls in
/// installEnabler and copyAnchors. An install that still has the old forms then needs Restore Steam and a new setup.
extension SteamSetup {
    public static let legacyToolID = "gluon"
    public static let legacyWine11ToolID = "gluon-wine11"
    public static let legacyRenames = [legacyToolID: toolID, legacyWine11ToolID: wine11ToolID]

    var legacyPlistBackup: URL { appURL.appendingPathComponent("Contents/Info.plist.before-gluon") }

    public var legacySignaturesDir: URL {
        paths.home.appendingPathComponent("Library/Application Support/notproton/signatures/macos.arm64")
    }

    /// Exact filenames and SHA-256 digests of the legacy signature files previously copied by Gluon.
    public static let legacySignatureHashes: [String: String] = [
        "1788400362.json": "9984ec968fb912e6e24c3f2d82635436eba88bb6c5f323d0e25d544ad30d8461",
        "1789086785.json": "f73ffc2df78956314b8d920ed1776a92346d56546002d126761c2eed0da0b799",
        "1790904859.json": "67ae1c883cc21822b2fedd70aa56670f613e01a5df772067caf4e672db6a6dc9"
    ]

    /// Older installs kept the backup inside Steam.app; it moves to Gluon's own folder (or is dropped if one exists).
    func migrateLegacyPlistBackup() throws {
        guard legacyPlistBackup.entryExists else { return }
        if plistBackup.isRegularFile {
            try FileManager.default.removeItem(at: legacyPlistBackup)
        } else {
            try FileManager.default.moveItem(at: legacyPlistBackup, to: plistBackup)
        }
    }

    /// Removes only the legacy signature files Gluon itself previously copied,
    /// matched by both filename and SHA-256 content, leaving directories and any user files untouched.
    public func cleanupLegacySignatures(expectedHashes: [String: String] = SteamSetup.legacySignatureHashes) {
        let fileManager = FileManager.default
        guard legacySignaturesDir.isExistingDirectory else { return }
        for (name, expectedHash) in expectedHashes {
            let fileURL = legacySignaturesDir.appendingPathComponent(name)
            guard fileURL.isRegularFile, let data = try? Data(contentsOf: fileURL) else { continue }
            if AnchorSync.sha256Hex(data) == expectedHash {
                try? fileManager.removeItem(at: fileURL)
            }
        }
    }
}
