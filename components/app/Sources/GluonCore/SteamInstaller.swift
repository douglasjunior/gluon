import Foundation

public enum InstallStep: Int, Comparable { case none = 0, register = 2, enabler = 3, setDefault = 4
    public static func < (a: InstallStep, b: InstallStep) -> Bool { a.rawValue < b.rawValue } }

/// Wraps `runtime/scripts/install-steam.sh`.
public struct SteamInstaller {
    public var runtime: URL
    public var dryRun: Bool
    public init(runtime: URL, dryRun: Bool = false) { self.runtime = runtime; self.dryRun = dryRun }
    public var script: URL { runtime.appendingPathComponent("scripts/install-steam.sh") }

    public func arguments(setDefault: Bool, uninstall: Bool) -> [String] {
        var a = [script.path, "--runtime", runtime.path, "--yes"]
        if uninstall { a.append("--uninstall-enabler") } else { a.append("--skip-gptk") }
        if setDefault && !uninstall { a.append("--set-default") }
        if dryRun { a.append("--dry-run") }
        return a
    }

    /// Parses a script line like "==> 3. Enable Steam Play..." into a step.
    public static func parseStep(_ line: String) -> InstallStep? {
        guard line.hasPrefix("==> ") else { return nil }
        let rest = line.dropFirst(4)
        guard let c = rest.first, let n = Int(String(c)) else { return nil }
        // "2b." (optional Wine 11) is not part of the wizard flow.
        if rest.dropFirst().first?.isLetter == true { return nil }
        return InstallStep(rawValue: n)
    }

    @discardableResult
    public func run(setDefault: Bool, uninstall: Bool = false,
                    onStep: (@Sendable (InstallStep) -> Void)? = nil,
                    onLine: (@Sendable (String) -> Void)? = nil) async throws -> ProcessResult {
        guard FileManager.default.isExecutableFile(atPath: script.path) else { throw GptkError.scriptMissing }
        return try await ProcessRunner.run("/bin/bash", arguments(setDefault: setDefault, uninstall: uninstall),
                                           timeout: 900) { line in
            onLine?(line)
            if let s = SteamInstaller.parseStep(line) { onStep?(s) }
        }
    }
}
