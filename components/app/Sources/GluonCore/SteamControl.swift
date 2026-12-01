import AppKit
import Foundation

public enum SteamControl {
    public static func isRunning() async -> Bool {
        let r = try? await ProcessRunner.run("/usr/bin/pgrep", ["-x", "steam_osx"], timeout: 5)
        return r?.status == 0
    }
    /// Asks Steam to quit and waits for it to exit. Steam ignores SIGTERM, so this uses the macOS quit event
    /// (`NSRunningApplication.terminate()`), then, if Steam is still up after `retryAfter`, `open steam://exit`.
    /// Never kills the process: Steam must be able to save its state. Returns false if it is still running at `timeout`.
    public static func quit(timeout: TimeInterval = 45, retryAfter: TimeInterval = 8, pollInterval: TimeInterval = 0.5,
                            running: () async -> Bool = { await SteamControl.isRunning() },
                            requestQuit: () async -> Void = { await SteamControl.requestQuitEvent() },
                            requestExitURL: () async -> Void = { await SteamControl.requestSteamExitURL() }) async -> Bool {
        guard await running() else { return true }
        await requestQuit()
        let start = Date()
        var retried = false
        while Date().timeIntervalSince(start) < timeout {
            if !(await running()) { return true }
            if !retried && Date().timeIntervalSince(start) >= retryAfter {
                retried = true
                await requestExitURL()
            }
            try? await Task.sleep(nanoseconds: UInt64(pollInterval * 1_000_000_000))
        }
        return !(await running())
    }
    public static func requestQuitEvent() async {
        await MainActor.run {
            for app in NSWorkspace.shared.runningApplications
            where app.bundleIdentifier == "com.valvesoftware.steam" || app.executableURL?.lastPathComponent == "steam_osx" {
                _ = app.terminate()
            }
        }
    }
    public static func requestSteamExitURL() async {
        _ = try? await ProcessRunner.run("/usr/bin/open", ["steam://exit"], timeout: 10)
    }
    public static func launch(appPath: String) async -> Bool {
        let r = try? await ProcessRunner.run("/usr/bin/open", ["-a", appPath], timeout: 15)
        return r?.ok ?? false
    }
}
