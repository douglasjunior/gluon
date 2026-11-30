import Foundation

public enum Rosetta {
    /// Rosetta is usable when an x86_64 binary runs.
    public static func isInstalled() async -> Bool {
        let r = try? await ProcessRunner.run("/usr/bin/arch", ["-x86_64", "/usr/bin/true"], timeout: 10)
        return r?.status == 0
    }
    /// Installs Rosetta 2 behind the standard macOS administrator prompt.
    public static func install() async -> Bool {
        let script = "do shell script \"/usr/sbin/softwareupdate --install-rosetta --agree-to-license\" with administrator privileges"
        let r = try? await ProcessRunner.run("/usr/bin/osascript", ["-e", script], timeout: 600)
        return r?.ok ?? false
    }
}
