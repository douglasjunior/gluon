import GluonKit

/// Pure ordered step plan for each job (presentation resolves localized titles/details). A setup (install or try-out)
/// gets its runtime before it quits Steam, so Steam stays usable during the long download.
public enum SetupJobPlan {
    public static func stepIDs(for kind: JobKind, setDefault: Bool) -> [String] {
        switch kind {
        case .install:
            var ids = [JobStepID.runtime, JobStepID.quit, JobStepID.legacyCompat, JobStepID.register, JobStepID.enabler]
            if setDefault {
                ids.append(JobStepID.setDefault)
            }
            return ids + [JobStepID.reopen]
        case .tryOut:
            return [JobStepID.runtime, JobStepID.quit, JobStepID.legacyCompat, JobStepID.openTryOut]
        case .restore:
            return [JobStepID.quit, JobStepID.remove, JobStepID.reopen]
        case .uninstall:
            return [JobStepID.quit, JobStepID.remove, JobStepID.files]
        }
    }

    /// Whether the job opens Steam again when it ends.
    public static func reopensSteam(for kind: JobKind) -> Bool {
        stepIDs(for: kind, setDefault: false).contains(JobStepID.reopen)
    }

    /// The job's first step on Steam, once Steam is closed: what follows getting the runtime and quitting Steam.
    public static func firstSteamStep(for kind: JobKind) -> String {
        stepIDs(for: kind, setDefault: false).first { $0 != JobStepID.runtime && $0 != JobStepID.quit }
            ?? JobStepID.quit
    }

    /// Steps that cannot stop half way: re-signing Steam.app, and opening Steam with Gluon (which saves the setup and
    /// starts Steam). Cancel waits for them.
    public static let uninterruptibleSteps: Set<String> = [JobStepID.enabler, JobStepID.openTryOut]

    /// Where cancelling a job leads.
    public enum CancelOutcome: Equatable, Sendable {
        /// A restore or uninstall stops where it is; the user is back on Home.
        case home
        /// An install stopped before it touched Steam: nothing to undo.
        case connect
        /// An install that already began changing Steam is undone (`SetupFlow.uninstall`) first.
        case undoThenConnect
    }

    /// Where Back leads from a failed job. Nil for an install, which may have changed Steam.app and offers Restore Steam
    /// instead.
    public static func exitAfterFailure(for kind: JobKind) -> CancelOutcome? {
        kind == .install ? nil : cancelOutcome(for: kind, steamTouched: false)
    }

    /// The runtime a setup over another build's install takes without asking: the one that is installed, when it is
    /// the only one. Its records are not read (ADR 0077), so with two the user says which.
    public static func runtimeToSetUpAgainWith(_ usable: [WineVariant]) -> WineVariant? {
        usable.count == 1 ? usable.first : nil
    }

    /// `steamTouched`: the install got past its runtime download to the step that quits Steam. `reinstall`: Gluon was
    /// set up before the job, so cancelling leaves what is there rather than taking Gluon out of Steam.
    public static func cancelOutcome(for kind: JobKind, steamTouched: Bool,
                                     reinstall: Bool = false) -> CancelOutcome {
        if reinstall { return .home }
        switch kind {
        case .install: return steamTouched ? .undoThenConnect : .connect
        case .tryOut: return .connect   // Steam.app is never changed, and the next launch replaces what it registered.
        case .restore, .uninstall: return .home
        }
    }
}
