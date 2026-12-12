import Foundation

/// Wine options every game prefix gets, written with `wine reg add` like the Steam keys.
enum WineSettings {
    /// Makes win32u build its own list of standard display modes (800x600, 1024x768 and so on) and accept mode
    /// changes without touching the Mac's display, scaling the fullscreen image to it instead. winemac only reports
    /// the host's native modes, so on a Retina display a game asking for a 4:3 mode otherwise finds none
    /// (ADR 0045). Wine reads the option as true for "Y", "y", "T", "t" and "1".
    static let emulateModeset = RegistryValue(
        key: #"HKCU\Software\Wine\X11 Driver"#, name: "EmulateModeset", type: "REG_SZ", data: "Y")

    /// Keeps winedbg from showing its "Program Error" dialog when a game crashes. A fullscreen game window stays in
    /// front of the dialog, so the game looks frozen and Steam keeps it running until someone finds the dialog;
    /// without it `winedbg --auto` ends the process and Steam sees the game exit (ADR 0038).
    static let noCrashDialog = RegistryValue(
        key: #"HKCU\Software\Wine\WineDbg"#, name: "ShowCrashDialog", type: "REG_DWORD", data: "0")

    static let all = [emulateModeset, noCrashDialog]

    /// Writes the settings user.reg lacks. user.reg is checked on every launch, so a prefix that Wine updated or
    /// that an older Gluon created gets them too, and a prefix that has them costs no `wine reg add`.
    static func ensure(wine: [String], env: [String: String], prefix: String, ops: Ops) {
        let userReg = FileSystem.readBytes(FileSystem.join(prefix, "user.reg")) ?? []
        for value in all where !userReg.containsUTF8(value.userRegLine) {
            ops.wine(value.addCommand(wine: wine), env: env, quiet: true)
        }
    }
}
