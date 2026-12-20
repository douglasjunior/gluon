import Foundation
import GluonKit

/// Opens a program of a game's Windows by running the installed launcher's `runprogram` verb with the variables
/// Steam would give the game (`ProgramRun`, ADR 0069). The process runs until the program and what it started have
/// ended, so `start` returns then.
public struct ProgramLauncher {
    /// The folder of the installed tool, where `gluon` is (`Paths.toolDir`).
    public let toolDir: URL
    public let appSupport: URL

    public init(toolDir: URL, appSupport: URL) {
        self.toolDir = toolDir
        self.appSupport = appSupport
    }

    private var launcher: URL { toolDir.appendingPathComponent("gluon") }

    /// The log the launcher writes for the last program.
    public var logFile: URL { URL(fileURLWithPath: ProgramRun.logPath(appSupport: appSupport.path)) }

    /// What the launcher runs with, for the game `installation`: Steam's variables, with the Steam client folder.
    public static func environment(for installation: GameInstallation, steamClientDir: URL) -> [String: String] {
        ProgramRun.environment(appId: installation.appId, compatData: installation.compatData.path,
                               installPath: installation.installPath.path, steamClientDir: steamClientDir.path)
    }

    /// Opens `file` (a shortcut or an executable on this Mac) with `arguments`.
    public func start(_ file: URL, arguments: [String] = [], environment: [String: String]) async -> ProgramOutcome {
        guard launcher.isRegularFile else {
            return .couldNotStart(L("Gluon's tool is not installed at %@.", launcher.path))
        }
        let tail = LastLines(limit: ProgramFailure.tailLines)
        let began = Date()
        do {
            let result = try await ProcessRunner.run(launcher.path, [ProgramRun.verb, file.path] + arguments,
                                                     env: environment,
                                                     inherit: ProgramRun.isInherited, onLine: { tail.add($0) })
            return .exited(status: result.status, seconds: Date().timeIntervalSince(began), tail: tail.lines)
        } catch {
            return .couldNotStart("\(error)")
        }
    }
}

/// The last lines a process printed, filled from `ProcessRunner`'s reader thread.
private final class LastLines: @unchecked Sendable {
    private let lock = NSLock()
    private let limit: Int
    private var kept: [String] = []

    init(limit: Int) { self.limit = limit }

    func add(_ line: String) {
        lock.lock()
        defer { lock.unlock() }
        kept.append(line)
        if kept.count > limit { kept.removeFirst(kept.count - limit) }
    }

    var lines: [String] {
        lock.lock()
        defer { lock.unlock() }
        return kept
    }
}
