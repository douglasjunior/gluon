import AppKit
import GluonCore
import GluonKit

/// "Report a problem": the log to attach and the GitHub form, filled in with what Gluon knows.
extension AppModel {
    /// The log that shows the problem; `game` nil is a problem with Gluon itself. Nil when it was never written.
    func problemLog(game: GameEntry?) -> URL? {
        let log = game == nil ? paths.setupLog : paths.lastRunLog
        return FileSystem.entryExists(log.path) ? log : nil
    }

    func openProblemForm(game: GameEntry?) {
        let subject = game.map {
            ProblemReport.Subject.game(name: $0.name, appId: $0.id, runtime: effectiveVariant(of: $0.id).title)
        }
        let system = "macOS \(macOS.majorVersion).\(macOS.minorVersion).\(macOS.patchVersion)"
        let report = ProblemReport(
            subject: subject ?? .app,
            language: ProblemReport.Language(localization: Bundle.main.preferredLocalizations.first),
            gluonVersion: version, mac: MacHardware.summary(), macOS: system,
            steamVersion: SteamClientVersion.lastStarted(paths: paths)
        )
        NSWorkspace.shared.open(report.url(newIssue: AppLinks.newIssue))
    }
}
