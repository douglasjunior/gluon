import Foundation
import GluonKit

/// `gluon-setup install` and `uninstall`: the development install over the same `SetupFlow` the app runs.
extension SetupCLI {
    struct InstallOptions: Equatable {
        var tool: URL
        /// Runtimes to link into `runtimes/<variant>`.
        var runtimes: [WineVariant: URL]
        var defaultVariant: WineVariant?
        var dryRun = false
        var skipGptk = false
        var assumeYes = false
        var setDefault = false
    }

    private static let installFlags: [String: WritableKeyPath<InstallOptions, Bool>] = [
        "--dry-run": \.dryRun, "--skip-gptk": \.skipGptk, "--yes": \.assumeYes, "--set-default": \.setDefault,
    ]

    /// The tool `scripts/build-tool.sh` builds.
    var defaultTool: URL { rootDirectory.appendingPathComponent("dist/tool") }

    /// Every runtime `scripts/build.sh --variant=<variant>` has built in the checkout.
    func builtRuntimes() -> [WineVariant: URL] {
        var found: [WineVariant: URL] = [:]
        for variant in WineVariant.allCases {
            if let dir = resolveDir(rootDirectory.appendingPathComponent("dist/runtimes/\(variant.rawValue)").path) {
                found[variant] = dir
            }
        }
        return found
    }

    /// Parses the `install` flags; a failure is the exit code to return after printing the error.
    func parseInstallOptions(_ args: [String]) -> (options: InstallOptions?, exitCode: Int32) {
        var options = InstallOptions(tool: defaultTool, runtimes: [:])
        var remaining = args[...]
        func fail(_ message: String, _ code: Int32) -> (options: InstallOptions?, exitCode: Int32) {
            err("ERROR: " + message + (code == ExitCode.usage ? "\n" + usage : ""))
            return (nil, code)
        }
        while let arg = remaining.popFirst() {
            switch arg {
            case "--tool":
                guard let value = remaining.popFirst() else { return fail("--tool needs a directory", ExitCode.usage) }
                guard let dir = resolveDir(value) else { return fail("tool \(value) not found", ExitCode.failure) }
                options.tool = dir
            case "--runtime":
                guard let value = remaining.popFirst(), let split = value.firstIndex(of: "="),
                      let variant = WineVariant(rawValue: String(value[..<split])) else {
                    return fail("--runtime needs <variant>=<dir>", ExitCode.usage)
                }
                let path = String(value[value.index(after: split)...])
                guard let dir = resolveDir(path) else { return fail("runtime \(path) not found", ExitCode.failure) }
                options.runtimes[variant] = dir
            case "--default-variant":
                guard let value = remaining.popFirst(), let variant = WineVariant(rawValue: value) else {
                    return fail("--default-variant needs a variant", ExitCode.usage)
                }
                options.defaultVariant = variant
            default:
                guard let flag = Self.installFlags[arg] else { return fail("unknown option \(arg)", ExitCode.usage) }
                options[keyPath: flag] = true
            }
        }
        if options.runtimes.isEmpty { options.runtimes = builtRuntimes() }
        return (options, ExitCode.success)
    }

    /// The runtime of games that choose none: the flag, else the one settings.json already names, else `cx` when it
    /// is linked, else the only runtime linked.
    func defaultVariant(for options: InstallOptions) -> WineVariant? {
        if let chosen = options.defaultVariant ?? GluonSettings.load(paths).defaultVariant { return chosen }
        if options.runtimes[WineVariant.fallback] != nil { return WineVariant.fallback }
        return options.runtimes.keys.min { $0.rawValue < $1.rawValue }
    }

    func install(_ args: [String]) async -> Int32 {
        let parsed = parseInstallOptions(args)
        guard let options = parsed.options else { return parsed.exitCode }
        guard let variant = defaultVariant(for: options) else {
            err("ERROR: no runtime to install: build one into dist/runtimes/<variant> "
                + "or pass --runtime <variant>=<dir>")
            return ExitCode.failure
        }
        let setup = SteamSetup(toolSource: options.tool, paths: paths, steamApp: steamApp, dryRun: options.dryRun)
        var flow = makeFlow(setup, assumeYes: options.assumeYes)
        flow.openGptkPage = { await GptkImporter.openDownloadPage(log: out, command: "./scripts/import-gptk.sh") }
        do {
            if !options.runtimes.isEmpty { try await flow.provideRuntime(.link(options.runtimes), onLine: out) }
            try await flow.install(defaultVariant: variant, skipGptk: options.skipGptk,
                                   setDefault: options.setDefault, onLine: out)
            if !options.dryRun { out("==> Undo with gluon-setup uninstall.") }
            return ExitCode.success
        } catch {
            err("ERROR: \(error)")
            return ExitCode.failure
        }
    }

    func uninstall(_ args: [String]) async -> Int32 {
        guard args.allSatisfy({ $0 == "--dry-run" || $0 == "--yes" }) else {
            err(usage)
            return ExitCode.usage
        }
        let setup = SteamSetup(toolSource: defaultTool, paths: paths, steamApp: steamApp,
                               dryRun: args.contains("--dry-run"))
        do {
            try await makeFlow(setup, assumeYes: args.contains("--yes")).uninstall(onLine: out)
            return ExitCode.success
        } catch {
            err("ERROR: \(error)")
            return ExitCode.failure
        }
    }

    private func makeFlow(_ setup: SteamSetup, assumeYes: Bool) -> SetupFlow {
        SetupFlow(setup, autoYes: assumeYes, confirm: { [readAnswer] prompt in
            guard let answer = readAnswer(prompt + " [y/N]") else { return false }
            return answer.lowercased().hasPrefix("y") && answer.count == 1
        }, macOS: macOS)
    }
}
