import Foundation
import GluonKit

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

    /// Rosetta is there, installed behind the administrator prompt when it was not: the one path of setup's Install
    /// button and of the download of any runtime that runs under it, so macOS asks for the user's consent the same way.
    /// `isInstalled` and `install` are injected so tests start no process.
    public static func ensureInstalled(isInstalled: () async -> Bool = Rosetta.isInstalled,
                                       install: () async -> Bool = Rosetta.install) async -> Bool {
        if await isInstalled() { return true }
        guard await install() else { return false }
        return await isInstalled()
    }

    /// The runtime can start: it does not run under Rosetta, or Rosetta is there (`ensureInstalled`).
    public static func ensureInstalled(for variant: WineVariant, isInstalled: () async -> Bool = Rosetta.isInstalled,
                                       install: () async -> Bool = Rosetta.install) async -> Bool {
        guard variant.needsRosetta else { return true }
        return await ensureInstalled(isInstalled: isInstalled, install: install)
    }
}
