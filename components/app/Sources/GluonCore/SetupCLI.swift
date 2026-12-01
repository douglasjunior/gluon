import Foundation
import GluonKit

/// Command line front end of the setup steps, the code behind `scripts/install-steam.sh` and `scripts/import-gptk.sh`
/// (thin shims around `gluon-setup`). Same flags as the old scripts. `GLUON_ROOT` is the directory above the shim: a staged
/// runtime (it has bin/wine) or the repo checkout.
public struct SetupCLI {
    public var env: [String: String]
    public var paths: Paths
    public var steamApp: String
    public var out: (String) -> Void
    public var err: (String) -> Void
    public var readAnswer: (String) -> String?

    public init(env: [String: String] = ProcessInfo.processInfo.environment, paths: Paths? = nil,
                steamApp: String = "/Applications/Steam.app",
                out: @escaping (String) -> Void = { print($0) },
                err: @escaping (String) -> Void = { FileHandle.standardError.write(Data(($0 + "\n").utf8)) },
                readAnswer: @escaping (String) -> String? = { p in print(p, terminator: " "); fflush(stdout); return readLine() }) {
        self.env = env
        self.paths = paths ?? Paths(home: env["HOME"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser)  // like the scripts: $HOME wins
         self.steamApp = steamApp; self.out = out; self.err = err; self.readAnswer = readAnswer
    }

    /// The runtime to operate on: the staged runtime the shim lives in, else `$GLUON_RUNTIME`, else `<repo>/dist/gluon`.
    public func defaultRuntime() -> URL {
        let root = URL(fileURLWithPath: env["GLUON_ROOT"] ?? FileManager.default.currentDirectoryPath)
        if FileManager.default.isExecutableFile(atPath: root.appendingPathComponent("bin/wine").path) { return root }
        if let r = env["GLUON_RUNTIME"], !r.isEmpty { return URL(fileURLWithPath: r) }
        return root.appendingPathComponent("dist/gluon")
    }

    func resolveDir(_ p: String) -> URL? {
        let u = URL(fileURLWithPath: p).resolvingSymlinksInPath()
        return FS.isDir(u.path) ? u : nil
    }

    /// Returns the process exit status.
    public func run(_ args: [String]) async -> Int32 {
        guard let cmd = args.first else { err(usage); return 2 }
        switch cmd {
        case "install-steam": return await installSteam(Array(args.dropFirst()))
        case "import-gptk": return await importGptk(Array(args.dropFirst()))
        case "-h", "--help": out(usage); return 0
        default: err("gluon-setup: unknown command \(cmd)\n" + usage); return 2
        }
    }

    public var usage: String {
        """
        usage: gluon-setup install-steam [--runtime <dir>] [--dry-run] [--skip-gptk] [--yes] [--set-default]
                                         [--with-wine11] [--uninstall-enabler] [--uninstall-wine11]
               gluon-setup import-gptk [--dist <dir>] <GPTK .dmg or extracted folder> | --open
        """
    }

    func installSteam(_ args: [String]) async -> Int32 {
        var runtime = defaultRuntime()
        var dry = false, skipGptk = false, yes = false, uninstall = false, wine11 = false, uninstall11 = false, setDefault = false
        var a = args[...]
        while let arg = a.popFirst() {
            switch arg {
            case "--runtime":
                guard let v = a.popFirst() else { err("ERROR: --runtime needs a directory"); return 2 }
                guard let d = resolveDir(v) else { err("ERROR: runtime \(v) not found"); return 1 }
                runtime = d
            case "--dry-run": dry = true
            case "--skip-gptk": skipGptk = true
            case "--yes": yes = true
            case "--uninstall-enabler": uninstall = true
            case "--with-wine11": wine11 = true
            case "--uninstall-wine11": uninstall11 = true
            case "--set-default": setDefault = true
            default: err("ERROR: unknown option \(arg)\n" + usage); return 2
            }
        }
        let root = URL(fileURLWithPath: env["GLUON_ROOT"] ?? FileManager.default.currentDirectoryPath)
        let setup = SteamSetup(runtime: runtime, paths: paths, steamApp: steamApp, dryRun: dry,
                               wine11Runtime: root.appendingPathComponent("dist/gluon-wine11"))
        var flow = SetupFlow(setup, autoYes: yes, confirm: { [readAnswer] p in
            guard let r = readAnswer(p + " [y/N]") else { return false }
            return r.lowercased().hasPrefix("y") && r.count == 1
        })
        flow.openGptkPage = { await GptkImporter.openDownloadPage(log: out, command: "./scripts/import-gptk.sh") }
        do {
            if uninstall11 { try flow.uninstallWine11(onLine: out) }
            else if uninstall { try await flow.uninstall(onLine: out) }
            else { try await flow.install(skipGptk: skipGptk, withWine11: wine11, setDefault: setDefault, onLine: out) }
            return 0
        } catch { err("ERROR: \(error)"); return 1 }
    }

    func importGptk(_ args: [String]) async -> Int32 {
        var runtime = defaultRuntime()
        var a = args[...]
        if a.first == "--dist" {
            a.removeFirst()
            guard let v = a.popFirst() else { err("ERROR: --dist needs a directory"); return 2 }
            guard let d = resolveDir(v) else { err("ERROR: dist directory \(v) not found"); return 1 }
            runtime = d
        }
        guard let src = a.first else { err(usage); return 2 }
        if src == "--open" { await GptkImporter.openDownloadPage(log: out); return 0 }
        do {
            try await GptkImporter(runtime: runtime, paths: paths).importToolkit(from: URL(fileURLWithPath: src), onLine: { [out, err] l in
                if l.hasPrefix("WARNING") { err(l) } else { out(l) }
            })
            return 0
        } catch GptkError.notFound(let p) { err("ERROR: \(p) not found"); return 1 }
        catch GptkError.noRuntimeFolder { err("ERROR: no redist/lib or lib/external folder found in the toolkit"); return 1 }
        catch GptkError.notSignedByApple(let n) { err("ERROR: \(n) is not signed by Apple; refusing to import it (download the toolkit again from Apple)"); return 1 }
        catch { err("ERROR: \(error)"); return 1 }
    }
}
