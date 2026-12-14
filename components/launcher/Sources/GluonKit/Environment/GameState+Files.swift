import Foundation

/// The `games/<appid>.json` files, read and written by the launcher and by Gluon.app through these functions only.
/// Both sides write whole files atomically (`FileSystem.writeText`) and reload before changing their own fields.
extension GameState {
    public static let folderName = "games"
    private static let fileExtension = ".json"

    public static func directory(appSupport: String) -> String { FileSystem.join(appSupport, folderName) }

    /// Steam app ids are numbers; anything else would be a path component Gluon must not build.
    public static func isValid(appId: String) -> Bool {
        !appId.isEmpty && appId.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// The app id a file in the games folder belongs to, or nil for any other name (a temporary file, a note).
    public static func appId(fileName: String) -> String? {
        guard fileName.hasSuffix(fileExtension) else { return nil }
        let id = String(fileName.dropLast(fileExtension.count))
        return isValid(appId: id) ? id : nil
    }

    static func path(appSupport: String, appId: String) -> String {
        FileSystem.join(directory(appSupport: appSupport), appId + fileExtension)
    }

    /// The saved state of `appId`, or the defaults when there is none (or `appId` is not a Steam app id).
    public static func load(appSupport: String, appId: String) -> GameState {
        guard isValid(appId: appId),
              let bytes = FileSystem.readBytes(path(appSupport: appSupport, appId: appId)) else { return GameState() }
        return decode(Data(bytes))
    }

    /// Saves the state through `ops`, so a dry run only reports it.
    public func save(appSupport: String, appId: String, ops: Ops = Ops()) throws {
        guard GameState.isValid(appId: appId), let text = String(data: try encoded(), encoding: .utf8) else { return }
        try ops.createDirectories(GameState.directory(appSupport: appSupport))
        try ops.writeFile(GameState.path(appSupport: appSupport, appId: appId), text)
    }

    /// Applies `change` to the file as it is now, keeping only what it does to the launcher's fields
    /// (`takeLauncherFields`): the app may have saved its own fields since the launcher last read the file, and the
    /// launcher never writes them. Saves only when the file changes. A launch that is not a game's (`appId` is no
    /// Steam app id) changes nothing. Never throws: the facts are advisory, and the launch goes on without them.
    /// Returns false when the change could not be saved.
    @discardableResult
    static func update(appSupport: String, appId: String, ops: Ops, _ change: (inout GameState) -> Void) -> Bool {
        guard isValid(appId: appId) else { return false }
        var state = load(appSupport: appSupport, appId: appId)
        var changed = state
        change(&changed)
        let before = state
        state.takeLauncherFields(from: changed)
        guard state != before else { return true }
        do {
            try state.save(appSupport: appSupport, appId: appId, ops: ops)
            return true
        } catch {
            ops.notice("gluon: cannot save the state of app \(appId): \(error)\n")
            return false
        }
    }

    // MARK: Detection

    /// Whether the Direct3D generations must be read from the executable again: it is another file than the one the
    /// state was read from, or the same file changed.
    func needsScan(exe: String, mtime: Double) -> Bool { self.exe != exe || exeMtime != mtime }

    /// The state of `appId` with its Direct3D generations up to date for `program`, or nil when `program` is not a
    /// file on disk or `appId` is not a Steam app id (this launch is not a game run Gluon can describe). The
    /// executable is scanned only when `needsScan` says so, and the state is saved only then, through `update`.
    static func refreshed(appSupport: String, appId: String, program: String, ops: Ops) -> GameState? {
        guard isValid(appId: appId), FileSystem.isFile(program), let mtime = FileSystem.mtime(program) else {
            return nil
        }
        let exe = FileSystem.absolutePath(program)
        var state = load(appSupport: appSupport, appId: appId)
        guard state.needsScan(exe: exe, mtime: mtime) else { return state }
        state.directX = DirectXDetector.scan(exe: exe)
        state.exe = exe
        state.exeMtime = mtime
        // Detection is advisory: a state that cannot be saved only costs a rescan on the next start.
        update(appSupport: appSupport, appId: appId, ops: ops) { $0.takeLauncherFields(from: state) }
        return state
    }
}
