import Foundation

public enum SteamControl {
    public static func isRunning() async -> Bool {
        let r = try? await ProcessRunner.run("/usr/bin/pgrep", ["-x", "steam_osx"], timeout: 5)
        return r?.status == 0
    }
    /// Sends SIGTERM to `steam_osx` and waits for it to exit cleanly (no Automation/AppleScript TCC prompt needed).
    public static func quit(timeout: TimeInterval = 25) async -> Bool {
        guard await isRunning() else { return true }
        _ = try? await ProcessRunner.run("/usr/bin/pkill", ["-TERM", "-x", "steam_osx"], timeout: 5)
        let deadline = Date().addingTimeInterval(timeout)
        let resendAt = Date().addingTimeInterval(8)
        var resent = false
        while Date() < deadline {
            if !(await isRunning()) { return true }
            if !resent && Date() >= resendAt {
                resent = true
                _ = try? await ProcessRunner.run("/usr/bin/pkill", ["-TERM", "-x", "steam_osx"], timeout: 5)
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        return false
    }
    public static func launch(appPath: String) async -> Bool {
        let r = try? await ProcessRunner.run("/usr/bin/open", ["-a", appPath], timeout: 15)
        return r?.ok ?? false
    }
}
