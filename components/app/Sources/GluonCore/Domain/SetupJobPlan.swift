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
            return [JobStepID.runtime, JobStepID.quit, JobStepID.openTryOut]
        case .restore:
            return [JobStepID.quit, JobStepID.remove, JobStepID.reopen]
        case .uninstall:
            return [JobStepID.quit, JobStepID.remove, JobStepID.files]
        }
    }

    /// Where cancelling a job leads.
    public enum CancelOutcome: Equatable, Sendable {
        /// A restore or uninstall stops where it is; the user is back on Home.
        case home
        /// An install stopped before it touched Steam: nothing to undo.
        case connect
        /// An install that already began changing Steam is undone (`SetupFlow.uninstall`) first.
        case undoThenConnect
    }

    /// `steamTouched`: the install got past its runtime download to the step that quits Steam.
    public static func cancelOutcome(for kind: JobKind, steamTouched: Bool) -> CancelOutcome {
        switch kind {
        case .install: return steamTouched ? .undoThenConnect : .connect
        case .tryOut: return .connect   // Steam.app is never changed, and the next launch replaces what it registered.
        case .restore, .uninstall: return .home
        }
    }
}
