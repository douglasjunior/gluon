import Foundation

enum Spawn {
    /// Runs the command and waits. Returns the exit status, or -signal when the child was killed by a signal.
    /// `stdout` captures stdout and stderr together; `quiet` discards both.
    static func run(_ cmd: [String], env: [String: String], quiet: Bool = false, stdout: FileHandle? = nil,
                    cwd: String? = nil) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: cmd[0])
        process.arguments = Array(cmd.dropFirst())
        process.environment = env
        if let cwd = cwd { process.currentDirectoryURL = URL(fileURLWithPath: cwd) }
        if quiet {
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
        } else if let out = stdout {
            process.standardOutput = out
            process.standardError = out
        }
        do { try process.run() } catch {
            writeStderr("gluon: cannot run \(cmd[0]): \(error)\n")
            return 127
        }
        process.waitUntilExit()
        let killedBySignal = process.terminationReason == .uncaughtSignal
        return killedBySignal ? -process.terminationStatus : process.terminationStatus
    }
}
