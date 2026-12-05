import AppKit
import Foundation

/// What the setup flows need from a running Steam. A protocol so the view model does not shell out directly and
/// tests can fake Steam.
public protocol SteamControlling: Sendable {
    func isRunning() async -> Bool
    /// Asks Steam to quit and waits for it to exit; false if it is still running afterwards.
    func quit() async -> Bool
    func launch(appPath: String) async -> Bool
}

/// The real Steam: `pgrep`, the macOS quit event and `open`.
public struct LiveSteamControl: SteamControlling {
    public init() {}

    public func isRunning() async -> Bool { await SteamControl.isRunning() }
    public func quit() async -> Bool { await SteamControl.quit() }
    public func launch(appPath: String) async -> Bool { await SteamControl.launch(appPath: appPath) }
}

public enum SteamControl {
    private static let bundleIdentifier = "com.valvesoftware.steam"
    private static let processName = "steam_osx"

    public static func isRunning() async -> Bool {
        let result = try? await ProcessRunner.run("/usr/bin/pgrep", ["-x", processName], timeout: 5)
        return result?.status == 0
    }

    /// Asks Steam to quit and waits for it to exit. Steam ignores SIGTERM, so this uses the macOS quit event
    /// (`NSRunningApplication.terminate()`), then, if Steam is still up after `retryAfter`, `open steam://exit`.
    /// Never kills the process: Steam must be able to save its state. Returns false if it is still running at
    /// `timeout`.
    public static func quit(timeout: TimeInterval = 45, retryAfter: TimeInterval = 8,
                            pollInterval: TimeInterval = 0.5,
                            running: () async -> Bool = { await SteamControl.isRunning() },
                            requestQuit: () async -> Void = { await SteamControl.requestQuitEvent() },
                            requestExitURL: () async -> Void = {
                                await SteamControl.requestSteamExitURL()
                            }) async -> Bool {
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
            where app.bundleIdentifier == bundleIdentifier || app.executableURL?.lastPathComponent == processName {
                _ = app.terminate()
            }
        }
    }

    public static func requestSteamExitURL() async {
        _ = try? await ProcessRunner.run("/usr/bin/open", ["steam://exit"], timeout: 10)
    }

    public static func launch(appPath: String) async -> Bool {
        let result = try? await ProcessRunner.run("/usr/bin/open", ["-a", appPath], timeout: 15)
        return result?.ok ?? false
    }
}
