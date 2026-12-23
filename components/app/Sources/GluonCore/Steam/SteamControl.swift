import AppKit
import Foundation
import GluonKit

/// Detects, quits and opens Steam: `pgrep`, the macOS quit event, Apple Events to the running Steam and `open`.
public enum SteamControl {
    private static let bundleIdentifier = "com.valvesoftware.steam"

    /// SteamProcess.isRunning off the caller's thread, so the UI never waits on pgrep.
    public static func isRunning() async -> Bool {
        await Task.detached { SteamProcess.isRunning() }.value
    }

    /// Asks Steam to quit and waits for it to exit. Steam ignores SIGTERM, so this uses the macOS quit event
    /// (`NSRunningApplication.terminate()`), then, if Steam is still up after `retryAfter`, its `steam://exit` URL.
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
            for app in runningSteam() { _ = app.terminate() }
        }
    }

    /// Sends `steam://exit` to the Steam processes that are running, as a "get URL" Apple Event addressed to each by
    /// its pid. Steam often takes longer than `retryAfter` to quit; `open steam://exit` reaching it after it has
    /// exited would launch Steam again, so the URL never goes through Launch Services.
    public static func requestSteamExitURL() async {
        let pids = await MainActor.run { runningSteam().map(\.processIdentifier) }
        await Task.detached {
            for pid in pids { sendURL(exitURL, toProcess: pid) }
        }.value
    }

    private static let exitURL = "steam://exit"
    /// Long enough for macOS to deliver the event; Steam does not reply to it.
    private static let appleEventTimeout: TimeInterval = 5

    @MainActor
    private static func runningSteam() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter {
            $0.bundleIdentifier == bundleIdentifier || $0.executableURL?.lastPathComponent == SteamProcess.name
        }
    }

    private static func sendURL(_ url: String, toProcess pid: pid_t) {
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kInternetEventClass),
                                           eventID: AEEventID(kAEGetURL),
                                           targetDescriptor: NSAppleEventDescriptor(processIdentifier: pid),
                                           returnID: AEReturnID(kAutoGenerateReturnID),
                                           transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(NSAppleEventDescriptor(string: url), forKeyword: AEKeyword(keyDirectObject))
        _ = try? event.sendEvent(options: [.noReply], timeout: appleEventTimeout)
    }

    public static func launch(appPath: String) async -> Bool {
        await open(["-a", appPath])?.ok ?? false
    }

    /// Runs `open` to start or bring forward Steam; nil when it cannot run. `open` hands its environment to Steam,
    /// which writes its own into the crash dumps it uploads, so only what `passesOn` accepts goes through.
    static func open(_ arguments: [String], opener: String = "/usr/bin/open") async -> ProcessResult? {
        try? await ProcessRunner.run(opener, arguments, inherit: passesOn, timeout: 15)
    }

    /// The user's session, and Gluon's variables, which the enabler inside Steam and the launcher of its games read.
    static func passesOn(_ key: String) -> Bool {
        ProgramRun.passesOn(key) || key == AppEnvKey.shell || key.hasPrefix(AppEnvKey.gluonPrefix)
    }
}
