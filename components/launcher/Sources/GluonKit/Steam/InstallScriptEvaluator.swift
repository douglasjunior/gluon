/// Steam's install script evaluator (ADR 0072). Before a game starts, Steam turns the install scripts of the game and
/// of its redistributables (registry keys, "Run Process" installers) into an `evaluatorscript_<app>.vdf` and runs
/// `<tool> run <steam>/legacycompat/iscriptevaluator.exe legacycompat\evaluatorscript_<app>.vdf` from its own program
/// folder, as it does for any compatibility tool. Linux Steam ships the evaluator there; macOS Steam's `legacycompat`
/// folder is empty, so the run failed and no script ever took effect. Setup fetches Valve's copy
/// (`LegacyCompat.files`), and the launcher runs that copy when Steam names one that is not there.
enum InstallScriptEvaluator {
    static let fileName = "iscriptevaluator.exe"
    private static let folderName = "legacycompat"

    /// Whether `program` is the evaluator in a `legacycompat` folder, wherever Steam keeps it.
    static func isEvaluator(_ program: String) -> Bool {
        let path = program.replacingOccurrences(of: "\\", with: "/")
        return FileSystem.basename(path).lowercased() == fileName
            && FileSystem.basename(FileSystem.dirname(path)).lowercased() == folderName
    }

    /// The command of a `run` of the evaluator Steam named, with Gluon's fetched copy in its place and the folder to run
    /// it from, or nil when `args` is not an evaluator run or the file is where Steam said it is (a Steam that ships it
    /// keeps its own run). The evaluator starts `legacycompat\SteamService.exe` for each "Run Process" step, relative
    /// to its working folder, which on Linux is the Steam folder that holds `legacycompat`. macOS Steam starts the
    /// launcher in a folder whose `legacycompat` holds only the script, and Steam's folders are not Gluon's to fill, so
    /// the evaluator runs from Gluon's app-support folder, whose `legacycompat` holds both files, and the script Steam
    /// wrote (relative to Steam's folder) is named by its full path. A copy that setup has not fetched is a notice and
    /// nil, so the run fails as it did without Gluon.
    static func replacement(args: [String], appSupport: String, ops: Ops) -> (args: [String], cwd: String)? {
        guard let program = args.first, isEvaluator(program), !FileSystem.isFile(program) else { return nil }
        let folder = LegacyCompat.sourceDir(appSupport: appSupport)
        let fetched = FileSystem.join(folder, fileName)
        guard FileSystem.isFile(fetched) else {
            ops.notice("gluon: Steam's \(fileName) is missing and Gluon has not fetched Valve's copy; "
                + "run Gluon's setup (ADR 0072)\n")
            return nil
        }
        return ([fetched] + args.dropFirst().map(scriptPath), appSupport)
    }

    /// `argument` as a full Windows path when it names a file relative to the launcher's folder, else unchanged.
    private static func scriptPath(_ argument: String) -> String {
        let host = FileSystem.absolutePath(argument.replacingOccurrences(of: "\\", with: "/"))
        return FileSystem.isFile(host) ? FileSystem.windowsPath(of: host) : argument
    }
}
