import Foundation

/// The lower DirectX path of games that ship more than one (ADR 0048).
/// The game runs its preferred generation unless the user chose the lower one in Gluon.app; then the launcher hides
/// the preferred generation's DLLs and the game falls back by itself.
enum LowerDirectX {

    /// The game's state with its Direct3D generations up to date, or nil when this launch is not a game run Gluon can
    /// describe (no Steam app id, no program on disk, quirks off). The executable is scanned again only when its path
    /// or modification time changed, and the state is saved only when the scan changed it.
    static func prepare(ctx: Context, env: [String: String], args: [String], ops: Ops) -> GameState? {
        let appId = Context.appId(env)
        guard !Quirks.isDisabled(env: env), GameState.isValid(appId: appId), let program = args.first,
              FileSystem.isFile(program), let mtime = FileSystem.mtime(program) else { return nil }
        let exe = FileSystem.absolutePath(program)
        let appSupport = ctx.appSupportDir
        var state = GameState.load(appSupport: appSupport, appId: appId)
        guard state.exe != exe || state.exeMtime != mtime else { return state }
        state.directX = DirectXDetector.scan(exe: exe)
        state.exe = exe
        state.exeMtime = mtime
        // Detection is advisory: a state that cannot be saved only costs a rescan on the next start.
        try? state.save(appSupport: appSupport, appId: appId, ops: ops)
        return state
    }

    /// The `WINEDLLOVERRIDES` entry that hides a generation: Wine then fails to load its DLLs and the game takes its
    /// next path.
    static func hidingOverride(_ version: DirectXVersion) -> String {
        version.dllNames.joined(separator: ",") + "=d"
    }

    /// `overrides` with the backend's entries for the generation's DLLs replaced by the hiding entry, so the result
    /// does not depend on which of two entries for one DLL Wine honors.
    static func hiding(_ version: DirectXVersion, in overrides: [String]) -> [String] {
        let hidden = Set(version.dllNames)
        let kept = overrides.filter { entry in
            !(entry.split(separator: "=", maxSplits: 1).first.map { hidden.contains(String($0)) } ?? false)
        }
        return kept + [hidingOverride(version)]
    }

    /// The line the launcher prints when it hides a generation.
    static func notice(hiding version: DirectXVersion) -> String {
        "gluon: lower DirectX chosen for this game, hiding Direct3D \(version.rawValue) "
            + "(\(version.dllNames.joined(separator: ", ")))\n"
    }
}
