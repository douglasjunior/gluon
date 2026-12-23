import Foundation
import GluonKit

/// Lists the programs a game's Windows shows in its Start menu and on its Desktop, from the prefix's folders. Reads
/// only; a prefix is never created or changed (ADR 0069).
public struct PrefixProgramFinder {
    private static let skippedProfiles: Set<String> = ["public", "default"]
    private static let startMenu = "Microsoft/Windows/Start Menu"
    private static let programsFolder = "Programs"

    /// The prefix's `drive_c`.
    public let driveC: URL

    public init(prefix: URL) { driveC = URL(fileURLWithPath: PrefixSlots.driveC(of: prefix.path)) }

    /// The all-users Start menu, then each real profile's (symlinked profiles are the login name's alias, and Public
    /// and Default hold none of the user's), then those profiles' Desktops.
    public func programs() -> [PrefixProgram] {
        let profiles = realProfiles()
        let allUsers = driveC.appendingPathComponent("ProgramData").appendingPathComponent(Self.startMenu)
        var found = shortcuts(in: allUsers)
        for profile in profiles {
            let roaming = profile.appendingPathComponent("AppData/Roaming")
            found += shortcuts(in: roaming.appendingPathComponent(Self.startMenu))
        }
        for profile in profiles { found += shortcuts(in: profile.appendingPathComponent("Desktop")) }
        return PrefixProgram.listed(found)
    }

    /// The file that opens `choice` in this prefix now, nil when the prefix does not have it.
    public func file(of choice: ProgramChoice) -> URL? {
        switch choice {
        case .listed(let program):
            return programs().first { $0.title.caseInsensitiveCompare(program.title) == .orderedSame }?.url
        case .picked(let file):
            return file.entryExists ? file : nil
        }
    }

    private func realProfiles() -> [URL] {
        let users = driveC.appendingPathComponent("users")
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: users.path)) ?? []).sorted()
        return names.compactMap { name in
            let profile = users.appendingPathComponent(name)
            guard !Self.skippedProfiles.contains(name.lowercased()), profile.isExistingDirectory, !profile.isSymlink
            else { return nil }
            return profile
        }
    }

    /// The shortcuts under `root`, with the Start menu folder each is in below its `Programs` folder.
    private func shortcuts(in root: URL) -> [PrefixProgram] {
        guard root.isExistingDirectory else { return [] }
        let programs = root.appendingPathComponent(Self.programsFolder)
        var found: [PrefixProgram] = []
        let options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants]
        let keys: [URLResourceKey] = [.isDirectoryKey]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                          options: options) else { return [] }
        for case let url as URL in walker {
            guard !url.isExistingDirectory,
                  let title = PrefixProgram.title(ofShortcut: url.lastPathComponent) else { continue }
            found.append(PrefixProgram(url: url, title: title, folder: folder(of: url, below: programs)))
        }
        return found
    }

    /// The first folder between `programs` and the shortcut, nil for a shortcut elsewhere.
    private func folder(of url: URL, below programs: URL) -> String? {
        let base = programs.standardizedFileURL.pathComponents
        let parts = url.deletingLastPathComponent().standardizedFileURL.pathComponents
        guard parts.count > base.count, Array(parts.prefix(base.count)) == base else { return nil }
        return parts[base.count...].joined(separator: " / ")
    }
}
