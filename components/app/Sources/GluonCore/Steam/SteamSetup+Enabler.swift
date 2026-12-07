import Foundation
import GluonKit

/// Step: install / uninstall the enabler in Steam.app (reversible).
extension SteamSetup {
    /// The Info.plist `LSEnvironment` variable that makes dyld load the enabler into Steam.
    static let injectionVariable = "DYLD_INSERT_LIBRARIES"
    private static let enablerLibraryName = "libgluon_enabler.dylib"

    /// Backs up Info.plist, copies the enabler, sets LSEnvironment/DYLD_INSERT_LIBRARIES and ad-hoc re-signs Steam.app.
    public func installEnabler() async throws {
        let fileManager = FileManager.default
        do {
            try copyAnchors()
            try fileManager.createDirectory(at: plistBackup.deletingLastPathComponent(),
                                            withIntermediateDirectories: true)
            try migrateLegacyPlistBackup()
            // The backup must be the Info.plist Steam currently ships. If the live plist carries no injection (first
            // install, or Steam updated itself and replaced it), it is pristine and replaces any older backup, so a
            // later uninstall never rolls Steam's Info.plist back to a previous version.
            if !Self.hasInjection(plist) || !FileSystem.isFile(plistBackup.path) {
                if FileSystem.lexists(plistBackup.path) { try fileManager.removeItem(at: plistBackup) }
                try fileManager.copyItem(at: plist, to: plistBackup)
            }
            if FileSystem.lexists(enablerDestination.path) { try fileManager.removeItem(at: enablerDestination) }
            try fileManager.copyItem(at: enablerSource, to: enablerDestination)
            try Self.editLSEnvironment(plist) { $0[Self.injectionVariable] = enablerDestination.path }
            try await codesign(steamApp)
        } catch { throw SetupError(wrapping: error) }
    }

    /// Restores Info.plist from the backup (or clears the injected variable), removes the enabler and re-signs
    /// Steam.app.
    public func uninstallEnabler() async throws {
        let fileManager = FileManager.default
        do {
            if FileSystem.isFile(plistBackup.path) {
                if FileSystem.lexists(plist.path) { try fileManager.removeItem(at: plist) }
                try fileManager.moveItem(at: plistBackup, to: plist)
            } else if Self.hasInjection(plist) {
                try? Self.editLSEnvironment(plist) { $0.removeValue(forKey: Self.injectionVariable) }
            }
            if FileSystem.lexists(enablerDestination.path) { try fileManager.removeItem(at: enablerDestination) }
            try await codesign(steamApp)
        } catch { throw SetupError(wrapping: error) }
    }

    /// Whether an Info.plist already injects Gluon's enabler (i.e. it is not the plist Steam shipped).
    static func hasInjection(_ url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url),
              let root = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
                as? [String: Any],
              let value = (root["LSEnvironment"] as? [String: Any])?[injectionVariable] as? String else { return false }
        return value.contains(enablerLibraryName)
    }

    /// Edits `LSEnvironment` of an Info.plist in place (same on-disk format).
    static func editLSEnvironment(_ url: URL, _ change: (inout [String: Any]) -> Void) throws {
        let data = try Data(contentsOf: url)
        var format = PropertyListSerialization.PropertyListFormat.xml
        guard var root = try PropertyListSerialization.propertyList(from: data, options: [], format: &format)
                as? [String: Any] else {
            throw SetupError("\(url.path) is not a property list dictionary")
        }
        var environment = root["LSEnvironment"] as? [String: Any] ?? [:]
        change(&environment)
        root["LSEnvironment"] = environment
        // In place: keeps the inode.
        try PropertyListSerialization.data(fromPropertyList: root, format: format, options: 0).write(to: url)
    }

    /// Older installs kept the backup inside Steam.app; it moves to Gluon's own folder (or is dropped if one exists).
    private func migrateLegacyPlistBackup() throws {
        guard FileSystem.lexists(legacyPlistBackup.path) else { return }
        if FileSystem.isFile(plistBackup.path) {
            try FileManager.default.removeItem(at: legacyPlistBackup)
        } else {
            try FileManager.default.moveItem(at: legacyPlistBackup, to: plistBackup)
        }
    }
}
