import Foundation

/// What the user asked to open in a game's Windows.
public enum ProgramChoice: Equatable {
    /// An entry of the menu, which names a program rather than a file: each runtime's prefix has its own paths.
    case listed(PrefixProgram)
    /// A file picked in the file picker.
    case picked(URL)

    public var title: String {
        switch self {
        case .listed(let program): return program.title
        case .picked(let file): return PrefixProgram.title(ofFile: file)
        }
    }
}

/// A program a game's Windows lists in its Start menu or on its Desktop: a shortcut, which Wine's shell opens as
/// Windows does (`gluon runprogram`, ADR 0069). Nothing here reads the shortcut; Wine resolves it.
public struct PrefixProgram: Identifiable, Equatable {
    /// The shortcut's file on this Mac.
    public let url: URL
    /// The shortcut's file name without `.lnk`: what the Start menu shows.
    public let title: String
    /// The Start menu folder it is in (`Rockstar Games`); nil for the root of the menu and for the Desktop.
    public let folder: String?

    public var id: String { url.path }

    public init(url: URL, title: String, folder: String?) {
        self.url = url
        self.title = title
        self.folder = folder
    }

    /// What a program's file is called: its name without the extension.
    public static func title(ofFile file: URL) -> String { file.deletingPathExtension().lastPathComponent }

    /// The program the shortcut file `fileName` stands for, or nil when it is not one to list: only `.lnk` files, and
    /// not the shortcut of an uninstaller.
    public static func title(ofShortcut fileName: String) -> String? {
        let name = fileName as NSString
        guard name.pathExtension.lowercased() == "lnk" else { return nil }
        let title = name.deletingPathExtension
        guard !title.isEmpty, !title.lowercased().hasPrefix("uninstall") else { return nil }
        return title
    }

    /// One program per title (ignoring case), the first found: the Desktop usually repeats a Start menu shortcut.
    /// The result is sorted by title, then by folder.
    public static func listed(_ found: [PrefixProgram]) -> [PrefixProgram] {
        var seen = Set<String>()
        return found.filter { seen.insert($0.title.lowercased()).inserted }.sorted {
            let order = $0.title.localizedCaseInsensitiveCompare($1.title)
            if order != .orderedSame { return order == .orderedAscending }
            return ($0.folder ?? "") < ($1.folder ?? "")
        }
    }
}
