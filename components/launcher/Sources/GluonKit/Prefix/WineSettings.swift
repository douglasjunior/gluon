import Foundation

/// Wine options every game prefix gets, written with `wine reg add` like the Steam keys.
enum WineSettings {
    /// Makes win32u build its own list of standard display modes (800x600, 1024x768 and so on) and accept mode
    /// changes without touching the Mac's display, scaling the fullscreen image to it instead. winemac only reports
    /// the host's native modes, so on a Retina display a game asking for a 4:3 mode otherwise finds none
    /// (ADR 0045). Wine reads the option as true for "Y", "y", "T", "t" and "1".
    static let emulateModeset = RegistryValue(
        key: #"HKCU\Software\Wine\X11 Driver"#, name: "EmulateModeset", type: "REG_SZ", data: "Y")

    /// Writes the settings user.reg lacks. user.reg is checked on every launch, so a prefix that Wine updated or
    /// that an older Gluon created gets them too, and a prefix that has them costs no `wine reg add`.
    static func ensure(wine: [String], env: [String: String], prefix: String, ops: Ops) {
        let userReg = FileSystem.readBytes(FileSystem.join(prefix, "user.reg")) ?? []
        if userReg.containsUTF8("\"EmulateModeset\"=\"Y\"") { return }
        ops.wine(emulateModeset.addCommand(wine: wine), env: env, quiet: true)
    }
}
