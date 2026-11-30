import Foundation

public enum SteamControl {
    public static func isRunning() async -> Bool {
        let r = try? await ProcessRunner.run("/usr/bin/pgrep", ["-x", "steam_osx"], timeout: 5)
        return r?.status == 0
    }
    /// Quits Steam via AppleScript and waits for `steam_osx` to exit. Returns false on timeout.
    public static func quit(timeout: TimeInterval = 45) async -> Bool {
        guard await isRunning() else { return true }
        _ = try? await ProcessRunner.run("/usr/bin/osascript", ["-e", "tell application id \"com.valvesoftware.steam\" to quit"], timeout: 15)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if !(await isRunning()) { return true }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        return false
    }
    public static func launch(appPath: String) async -> Bool {
        let r = try? await ProcessRunner.run("/usr/bin/open", ["-a", appPath], timeout: 15)
        return r?.ok ?? false
    }
}
