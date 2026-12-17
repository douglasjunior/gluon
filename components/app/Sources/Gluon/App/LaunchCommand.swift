import Foundation

/// What the command line asks the executable to do.
enum LaunchCommand: Equatable {
    case help
    /// An unusable command line: the message for stderr (the exit status is 2).
    case invalid(String)
    /// Hidden: render the 1024 px app icon to this file, then exit.
    case renderIcon(path: String)
    #if DEBUG
    /// Debug builds: render every screen to PNG files in this folder, then exit.
    case renderSnapshots(directory: String)
    #endif
    case runApp

    static let usage = """
    Gluon — runs Windows games from Steam on Apple silicon Macs.

    Usage: Gluon [options]
      --dry-run          Do not change Steam or any file (testing).
      --icon <png>       Hidden: render the 1024 px app icon to <png>, then exit.
      -h, --help         Show this text and exit.

    Environment: GLUON_APP_SUPPORT, GLUON_STEAM_SUPPORT, GLUON_GPTK_DIR redirect Gluon's folders;
    GLUON_APP_TOOL stands in for the tool inside Gluon.app; GLUON_RUNTIME_CATALOG names a local runtime
    catalog (its .sig next to it), checked with GLUON_RUNTIME_CATALOG_KEY when set.
    """

    private static let knownOptions: Set<String> = {
        var options: Set<String> = ["--dry-run", "--icon", "--help", "-h"]
        #if DEBUG
        options.insert("--snapshot")   // `--snapshot <dir>`: render every screen to PNG files in <dir>, then exit
        #endif
        return options
    }()

    /// `arguments` is the full `CommandLine.arguments` (program name first).
    static func parse(_ arguments: [String]) -> LaunchCommand {
        if arguments.contains("--help") || arguments.contains("-h") { return .help }
        if let unknown = arguments.dropFirst().first(where: { $0.hasPrefix("--") && !knownOptions.contains($0) }) {
            return .invalid("Gluon: unknown option \(unknown)\n\(usage)")
        }
        if let index = arguments.firstIndex(of: "--icon") {
            guard index + 1 < arguments.count else { return .invalid("Gluon: --icon needs a file path") }
            return .renderIcon(path: arguments[index + 1])
        }
        #if DEBUG
        if let index = arguments.firstIndex(of: "--snapshot") {
            guard index + 1 < arguments.count else { return .invalid("Gluon: --snapshot needs a folder") }
            return .renderSnapshots(directory: arguments[index + 1])
        }
        #endif
        return .runApp
    }
}
