import Foundation

/// Entry point logic of the `gluon` executable (Steam runs `<tool dir>/gluon <verb> <program> [args...]`).
public enum Launcher {
    static let dryKeys = ["GLUON_", "WINE", "DXMT_", "DYLD_", "STEAM_", "NOTPROTON_", "VK_", "MTL_"]

    /// Resolves the runtime root from the executable's own path (symlinks resolved), like realpath of the executable path.
    public static func runtimeRoot(executable: String) -> String { FS.dirname(FS.realpath(executable)) }

    public static func main(argv: [String], ctx: Context, ops: Ops) -> Int32 {
        if argv.count < 2 {
            ops.stderr(launcherUsage + "\n")
            return 2
        }
        let verb = argv[1]
        var args = Array(argv.dropFirst(2))
        if verb == "getcompatpath" || verb == "getnativepath" {
            writeStdout((args.first ?? "") + "\n")
            return 0
        }
        guard ["waitforexitandrun", "run", "runinprefix"].contains(verb) else {
            ops.stderr("gluon: unknown verb \(verb)\n")
            return 2
        }
        let replaced = Quirks.replaceExe(env: ctx.env, args: args, stderr: ops.stderr)
        args = replaced.args
        let runCwd = replaced.cwd
        let built = EnvBuilder.build(ctx: ctx, env: ctx.env, args: args, ops: ops)
        let env = built.env
        var wine = [FS.join(ctx.root, "bin", "wine")]
        if (ctx.env["GLUON_ARCH"] ?? "rosetta") == "rosetta" {
            // /usr/bin/arch is SIP-protected and strips DYLD_* variables; re-apply them via env after it.
            let dyld = ["DYLD_FALLBACK_LIBRARY_PATH", "DYLD_FALLBACK_FRAMEWORK_PATH"].compactMap { k in env[k].map { "\(k)=\($0)" } }
            wine = ["/usr/bin/arch", "-x86_64", "/usr/bin/env"] + dyld + wine
        }
        do {
            if let prefix = env["WINEPREFIX"], !prefix.isEmpty {
                try PrefixSetup.prepare(ctx: ctx, env: env, wine: wine, prefix: prefix, backends: built.backends, ops: ops)
            }
            if verb == "waitforexitandrun" {
                let logDir = ctx.expand("Library/Application Support/gluon")
                try ops.makedirs(logDir)
                let bridge = FS.join(ctx.lib, "wine", "x86_64-windows", "gluon_bridge.exe")
                let cmd = wine + (FS.exists(bridge) ? [bridge] : []) + args
                let logPath = ctx.env["GLUON_LOG_FILE"].flatMap { $0.isEmpty ? nil : $0 } ?? FS.join(logDir, "last-run.log")
                if ops.dryRun { return dryReport(env: env, cmd: cmd, cwd: runCwd, log: logPath, ops: ops) }
                let fd = open(logPath, O_WRONLY | O_CREAT | O_TRUNC, 0o666)
                if fd < 0 { throw OSErr.errno(errno, logPath) }
                let lf = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                if let c = runCwd, !c.isEmpty { lf.write(Data("gluon: exe_replace -> \(args[0])\n".utf8)) }
                return Spawn.run(cmd, env: env, stdout: lf, cwd: runCwd.flatMap { $0.isEmpty ? nil : $0 })
            }
            if ops.dryRun { return dryReport(env: env, cmd: wine + args, cwd: nil, log: nil, ops: ops) }
            return Spawn.run(wine + args, env: env)
        } catch {
            ops.stderr("gluon: \(error)\n")
            return 1
        }
    }

    /// GLUON_DRY_RUN=1: the final environment (selected keys, sorted), command line, cwd and prefix actions.
    static func dryReport(env: [String: String], cmd: [String], cwd: String?, log: String?, ops: Ops) -> Int32 {
        var out = ["== env =="]
        for k in env.keys.sorted(by: { Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) })
        where dryKeys.contains(where: { k.hasPrefix($0) }) { out.append("\(k)=\(env[k]!)") }
        out.append("== cmd ==")
        out += cmd
        out += ["== cwd ==", (cwd?.isEmpty == false ? cwd! : "(inherit)"), "== log ==", log ?? "(none)", "== actions =="]
        out += ops.actions
        writeStdout(out.joined(separator: "\n") + "\n")
        return 0
    }
}
