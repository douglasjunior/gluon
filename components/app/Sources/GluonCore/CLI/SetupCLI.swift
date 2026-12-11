import Foundation

/// Command line front end of the setup steps, the code behind `scripts/install-steam.sh` and `scripts/import-gptk.sh`
/// (thin shims around `gluon-setup`). `GLUON_ROOT` is the directory above the shim: a staged runtime (it has
/// bin/wine) or the repo checkout.
public struct SetupCLI {
    private enum ExitCode {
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

    public init(env: [String: String] = ProcessInfo.processInfo.environment, paths: Paths? = nil,
                steamApp: String = SteamSetup.defaultSteamApp,
                out: @escaping (String) -> Void = { print($0) },
                err: @escaping (String) -> Void = { FileHandle.standardError.write(Data(($0 + "\n").utf8)) },
                readAnswer: @escaping (String) -> String? = { prompt in
                    print(prompt, terminator: " ")
                    fflush(stdout)
                    return readLine()
                }) {
        self.env = env
        // $HOME wins over the account home directory.
        self.paths = paths ?? Paths(home: env["HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser)
        self.steamApp = steamApp
        self.out = out
        self.err = err
        self.readAnswer = readAnswer
    }

    public var usage: String {
        """
        usage: gluon-setup install-steam [--runtime <dir>] [--dry-run] [--skip-gptk] [--yes] [--set-default]
                                         [--with-wine11] [--uninstall-enabler] [--uninstall-wine11]
               gluon-setup import-gptk [--dist <dir>] <GPTK .dmg or extracted folder> | --open
               gluon-setup fetch-legacycompat [--dry-run]
        """
    }

    /// The runtime to operate on: the staged runtime the shim lives in, else `$GLUON_RUNTIME`, else
    /// `<repo>/dist/gluon`.
    public func defaultRuntime() -> URL {
        let root = rootDirectory
        if FileManager.default.isExecutableFile(atPath: root.appendingPathComponent("bin/wine").path) { return root }
        if let runtime = env[AppEnvKey.runtime], !runtime.isEmpty { return URL(fileURLWithPath: runtime) }
        return root.appendingPathComponent("dist/gluon")
    }

    /// Returns the process exit status.
    public func run(_ args: [String]) async -> Int32 {
        guard let command = args.first else {
            err(usage)
            return ExitCode.usage
        }
        switch command {
        case "install-steam": return await installSteam(Array(args.dropFirst()))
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

    private var rootDirectory: URL {
        URL(fileURLWithPath: env[AppEnvKey.root] ?? FileManager.default.currentDirectoryPath)
    }

    func resolveDir(_ path: String) -> URL? {
        let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        return url.isExistingDirectory ? url : nil
    }

    // MARK: install-steam

    private struct InstallOptions {
        var runtime: URL
        var dryRun = false
        var skipGptk = false
        var assumeYes = false
        var uninstallEnabler = false
        var withWine11 = false
        var uninstallWine11 = false
        var setDefault = false
    }

    /// Parses the `install-steam` flags; a failure is the exit code to return after printing the error.
    private func parseInstallOptions(_ args: [String]) -> (options: InstallOptions?, exitCode: Int32) {
        var options = InstallOptions(runtime: defaultRuntime())
        var remaining = args[...]
        while let arg = remaining.popFirst() {
            switch arg {
            case "--runtime":
                guard let value = remaining.popFirst() else {
                    err("ERROR: --runtime needs a directory")
                    return (nil, ExitCode.usage)
                }
                guard let dir = resolveDir(value) else {
                    err("ERROR: runtime \(value) not found")
                    return (nil, ExitCode.failure)
                }
                options.runtime = dir
            case "--dry-run": options.dryRun = true
            case "--skip-gptk": options.skipGptk = true
            case "--yes": options.assumeYes = true
            case "--uninstall-enabler": options.uninstallEnabler = true
            case "--with-wine11": options.withWine11 = true
            case "--uninstall-wine11": options.uninstallWine11 = true
            case "--set-default": options.setDefault = true
            default:
                err("ERROR: unknown option \(arg)\n" + usage)
                return (nil, ExitCode.usage)
            }
        }
        return (options, ExitCode.success)
    }

    func installSteam(_ args: [String]) async -> Int32 {
        let parsed = parseInstallOptions(args)
        guard let options = parsed.options else { return parsed.exitCode }

        let setup = SteamSetup(runtime: options.runtime, paths: paths, steamApp: steamApp, dryRun: options.dryRun,
                               wine11Runtime: rootDirectory.appendingPathComponent("dist/gluon-wine11"))
        var flow = SetupFlow(setup, autoYes: options.assumeYes, confirm: { [readAnswer] prompt in
            guard let answer = readAnswer(prompt + " [y/N]") else { return false }
            return answer.lowercased().hasPrefix("y") && answer.count == 1
        })
        flow.openGptkPage = { await GptkImporter.openDownloadPage(log: out, command: "./scripts/import-gptk.sh") }
        do {
            if options.uninstallWine11 {
                try await flow.uninstallWine11(onLine: out)
            } else if options.uninstallEnabler {
                try await flow.uninstall(onLine: out)
            } else {
                try await flow.install(skipGptk: options.skipGptk, withWine11: options.withWine11,
                                       setDefault: options.setDefault, onLine: out)
                if !options.dryRun { out("==> Undo with --uninstall-enabler (and --uninstall-wine11 for Wine 11).") }
            }
            return ExitCode.success
        } catch {
            err("ERROR: \(error)")
            return ExitCode.failure
        }
    }

    // MARK: fetch-legacycompat

    /// Fetches Valve's legacycompat files into Gluon's app-support folder (ADR 0039); no Steam or runtime is touched.
    func fetchLegacyCompat(_ args: [String]) async -> Int32 {
        guard args.allSatisfy({ $0 == "--dry-run" }) else {
            err(usage)
            return ExitCode.usage
        }
        let setup = SteamSetup(runtime: defaultRuntime(), paths: paths, steamApp: steamApp,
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
        var runtime = defaultRuntime()
        var remaining = args[...]
        if remaining.first == "--dist" {
            remaining.removeFirst()
            guard let value = remaining.popFirst() else {
                err("ERROR: --dist needs a directory")
                return ExitCode.usage
            }
            guard let dir = resolveDir(value) else {
                err("ERROR: dist directory \(value) not found")
                return ExitCode.failure
            }
            runtime = dir
        }
        guard let source = remaining.first else {
            err(usage)
            return ExitCode.usage
        }
        if source == "--open" {
            await GptkImporter.openDownloadPage(log: out)
            return ExitCode.success
        }
        do {
            try await GptkImporter(runtime: runtime, paths: paths)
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
