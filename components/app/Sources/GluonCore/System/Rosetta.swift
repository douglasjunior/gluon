import Foundation

public enum Rosetta {
    /// Rosetta is usable when an x86_64 binary runs.
    public static func isInstalled() async -> Bool {
        let result = try? await ProcessRunner.run("/usr/bin/arch", ["-x86_64", "/usr/bin/true"], timeout: 10)
        return result?.status == 0
    }

    /// Installs Rosetta 2 behind the standard macOS administrator prompt.
    public static func install() async -> Bool {
        let command = "/usr/sbin/softwareupdate --install-rosetta --agree-to-license"
        let script = "do shell script \"\(command)\" with administrator privileges"
        let result = try? await ProcessRunner.run("/usr/bin/osascript", ["-e", script], timeout: 600)
        return result?.ok ?? false
    }
}
