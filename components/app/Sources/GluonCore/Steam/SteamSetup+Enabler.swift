import Foundation

/// Step: install / uninstall the enabler in Steam.app (reversible).
extension SteamSetup {
    /// The Info.plist `LSEnvironment` variable that makes dyld load the enabler into Steam.
    static let injectionVariable = "DYLD_INSERT_LIBRARIES"
    private static let enablerLibraryName = "libgluon_enabler.dylib"

    /// Backs up Info.plist, copies the enabler, sets LSEnvironment/DYLD_INSERT_LIBRARIES and ad-hoc re-signs Steam.app.
    public func installEnabler() async throws {
        let fileManager = FileManager.default
        do {
            try fileManager.createDirectory(at: plistBackup.deletingLastPathComponent(),
                                            withIntermediateDirectories: true)
            // The backup must be the Info.plist Steam currently ships. If the live plist carries no injection (first
            // install, or Steam updated itself and replaced it), it is pristine and replaces any older backup, so a
            // later uninstall never rolls Steam's Info.plist back to a previous version.
            if !Self.hasInjection(plist) || !plistBackup.isRegularFile {
                if plistBackup.entryExists { try fileManager.removeItem(at: plistBackup) }
                try fileManager.copyItem(at: plist, to: plistBackup)
            }
            try placeEnabler()
            // Only now: the anchors and the enabler are one build's pair, and a Steam.app that refuses the change
            // (App Management) must keep both of its own.
            try copyAnchors()
            try Self.editLSEnvironment(plist) { $0[Self.injectionVariable] = enablerDestination.path }
            try await codesign(steamApp)
        } catch { throw SetupError(wrapping: error) }
    }

    /// Puts the tool's enabler in Steam.app in one step. Without the App Management permission macOS lets a file there be
    /// deleted but not created, and Steam does not start when the enabler its Info.plist names is missing: the installed
    /// one stays until the new one is beside it.
    private func placeEnabler() throws {
        let fileManager = FileManager.default
        let staged = enablerDestination.appendingPathExtension("new")
        if staged.entryExists { try fileManager.removeItem(at: staged) }
        defer { try? fileManager.removeItem(at: staged) }
        try fileManager.copyItem(at: enablerSource, to: staged)
        guard rename(staged.path, enablerDestination.path) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno),
                          userInfo: [NSFilePathErrorKey: enablerDestination.path])
        }
    }

    /// Takes Gluon out of Steam.app: restores Info.plist from the backup (or clears the injected variable) when it
    /// injects the enabler, removes the enabler, and re-signs Steam.app only when it changed something there. A
    /// Steam.app without Gluon (try-out mode, or after Steam updated itself) is left untouched, so macOS never asks
    /// for App Management for nothing. Returns whether Steam.app changed.
    @discardableResult
    public func uninstallEnabler() async throws -> Bool {
        let fileManager = FileManager.default
        do {
            var changed = false
            if Self.hasInjection(plist) {
                if plistBackup.isRegularFile {
                    // In place: a Steam.app that refuses the change keeps the Info.plist it has.
                    try Data(contentsOf: plistBackup).write(to: plist)
                } else {
                    try Self.editLSEnvironment(plist) { $0.removeValue(forKey: Self.injectionVariable) }
                }
                changed = true
            }
            // A backup next to a plist without the injection is stale: Steam's own plist is already in place.
            if plistBackup.entryExists { try fileManager.removeItem(at: plistBackup) }
            if enablerDestination.entryExists {
                try fileManager.removeItem(at: enablerDestination)
                changed = true
            }
            if changed { try await codesign(steamApp) }
            return changed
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
}
