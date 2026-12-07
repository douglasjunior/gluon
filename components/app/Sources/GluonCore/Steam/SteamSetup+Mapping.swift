import Foundation
import GluonKit

/// Step: config.vdf mapping (which compat tool Steam uses).
extension SteamSetup {
    public enum MapOutcome: Equatable {
        case skippedSteamRunning, skippedNoConfig, unchanged
        case failed(String)
        case changed(backup: String?, changes: [String])
    }

    /// Edits config.vdf with the launcher's native editor (`SteamCompatMap`): legacy ids -> new ids, optional global
    /// default, backup first. Skipped (not an error) while Steam runs; a missing config.vdf is `.skippedNoConfig`.
    public func applyMapping(setDefault: Bool, renames: [String: String]? = nil) throws -> MapOutcome {
        try editMapping(renames: renames ?? Self.legacyRenames, setDefault: setDefault ? Self.toolID : nil,
                        unsetDefault: nil)
    }

    /// Turns "Gluon for every Windows game" on or off. On = `applyMapping(setDefault: true)`. Off removes only the
    /// global default ("0") and only when it points to Gluon: per-game choices and another tool's default are left
    /// as they are.
    public func setGlobalDefault(_ on: Bool) throws -> MapOutcome {
        on ? try applyMapping(setDefault: true)
           : try editMapping(renames: [:], setDefault: nil, unsetDefault: Self.toolID)
    }

    /// Uninstall: clears Gluon's tool names from config.vdf (those games fall back to Steam's own choice).
    public func clearMapping() throws -> MapOutcome {
        try applyMapping(setDefault: false, renames: [Self.toolID: "", Self.wine11ToolID: ""])
    }

    private func editMapping(renames: [String: String], setDefault: String?,
                             unsetDefault: String?) throws -> MapOutcome {
        if steamRunning() { return .skippedSteamRunning }
        guard FileSystem.isFile(configFile.path) else { return .skippedNoConfig }
        let options = SteamCompatMap.Options(config: configFile.path, backupDir: paths.backupsDir.path,
                                             renames: renames, setDefault: setDefault, unsetDefault: unsetDefault)
        do {
            let result = try SteamCompatMap.run(options, steamRunning: false)
            return result.changes.isEmpty ? .unchanged : .changed(backup: result.backup, changes: result.changes)
        } catch { throw SetupError(wrapping: error) }
    }
}
