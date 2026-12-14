import Foundation
import GluonKit

/// Command line front end of the setup steps, the code behind the scripts that wrap `gluon-setup`. It installs a
/// development build: the tool and runtimes built in the checkout `GLUON_ROOT` names (`dist/tool`,
/// `dist/runtimes/<variant>`), linked instead of downloaded. The install itself lives in SetupCLI+Install.swift.
public struct SetupCLI {
    enum ExitCode {
        static let success: Int32 = 0
        static let failure: Int32 = 1
        static let usage: Int32 = 2
    }

    public var env: [String: String]
    public var paths: Paths
    public var steamApp: String
    public var out: (String) -> Void
    public var err: (String) -> Void
    public var readAnswer: (String) -> String?
    /// The macOS the runtimes must run on; injectable so tests do not depend on the Mac that runs them.
    public var macOS: OperatingSystemVersion

    public init(env: [String: String] = ProcessInfo.processInfo.environment, paths: Paths? = nil,
                steamApp: String = SteamSetup.defaultSteamApp,
                out: @escaping (String) -> Void = { print($0) },
                err: @escaping (String) -> Void = { FileHandle.standardError.write(Data(($0 + "\n").utf8)) },
                readAnswer: @escaping (String) -> String? = { prompt in
                    print(prompt, terminator: " ")
                    fflush(stdout)
                    return readLine()
                },
                macOS: OperatingSystemVersion = SystemCheck.macOSVersion()) {
        self.env = env
        // $HOME wins over the account home directory.
        self.paths = paths ?? Paths(home: env["HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser)
        self.steamApp = steamApp
        self.out = out
        self.err = err
        self.readAnswer = readAnswer
        self.macOS = macOS
    }

    public var usage: String {
        """
        usage: gluon-setup install [--tool <dir>] [--runtime <variant>=<dir>]... [--default-variant <variant>]
                                   [--dry-run] [--skip-gptk] [--yes] [--set-default]
               gluon-setup uninstall [--dry-run] [--yes]
               gluon-setup import-gptk <GPTK .dmg or extracted folder> | --open
               gluon-setup fetch-legacycompat [--dry-run]
        variants: \(WineVariant.allCases.map(\.rawValue).joined(separator: ", "))
        """
    }

    /// Returns the process exit status.
    public func run(_ args: [String]) async -> Int32 {
        guard let command = args.first else {
            err(usage)
            return ExitCode.usage
        }
        switch command {
        case "install": return await install(Array(args.dropFirst()))
        case "uninstall": return await uninstall(Array(args.dropFirst()))
        case "import-gptk": return await importGptk(Array(args.dropFirst()))
        case "fetch-legacycompat": return await fetchLegacyCompat(Array(args.dropFirst()))
        case "-h", "--help":
            out(usage)
            return ExitCode.success
        default:
            err("gluon-setup: unknown command \(command)\n" + usage)
            return ExitCode.usage
        }
    }

    var rootDirectory: URL {
        URL(fileURLWithPath: env[AppEnvKey.root] ?? FileManager.default.currentDirectoryPath)
    }

    func resolveDir(_ path: String) -> URL? {
        let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        return url.isExistingDirectory ? url : nil
    }

    // MARK: fetch-legacycompat

    /// Fetches Valve's legacycompat files into Gluon's app-support folder (ADR 0039); no Steam or runtime is touched.
    func fetchLegacyCompat(_ args: [String]) async -> Int32 {
        guard args.allSatisfy({ $0 == "--dry-run" }) else {
            err(usage)
            return ExitCode.usage
        }
        let setup = SteamSetup(toolSource: defaultTool, paths: paths, steamApp: steamApp,
                               dryRun: args.contains("--dry-run"))
        do {
            try await SetupFlow(setup).fetchLegacyCompat(onLine: out)
            return ExitCode.success
        } catch {
            err("ERROR: \(error)")
            return ExitCode.failure
        }
    }

    // MARK: import-gptk

    func importGptk(_ args: [String]) async -> Int32 {
        guard args.count == 1, let source = args.first else {
            err(usage)
            return ExitCode.usage
        }
        if source == "--open" {
            await GptkImporter.openDownloadPage(log: out)
            return ExitCode.success
        }
        do {
            try await GptkImporter(paths: paths)
                .importToolkit(from: URL(fileURLWithPath: source), onLine: { [out, err] line in
                    if line.hasPrefix("WARNING") { err(line) } else { out(line) }
                })
            return ExitCode.success
        } catch GptkError.notFound(let path) {
            err("ERROR: \(path) not found")
        } catch GptkError.noRuntimeFolder {
            err("ERROR: no redist/lib or lib/external folder found in the toolkit")
        } catch GptkError.notSignedByApple(let name) {
            err("ERROR: \(name) is not signed by Apple; refusing to import it "
                + "(download the toolkit again from Apple)")
        } catch {
            err("ERROR: \(error)")
        }
        return ExitCode.failure
    }
}
