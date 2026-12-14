/// Pure ordered step plan for each job (presentation resolves localized titles/details). An install gets its runtime
/// before it quits Steam, so Steam stays usable during the long download.
public enum SetupJobPlan {
    public static func stepIDs(for kind: JobKind, setDefault: Bool) -> [String] {
        switch kind {
        case .install:
            var ids = [JobStepID.runtime, JobStepID.quit, JobStepID.legacyCompat, JobStepID.register, JobStepID.enabler]
            if setDefault {
                ids.append(JobStepID.setDefault)
            }
            return ids + [JobStepID.reopen]
        case .restore:
            return [JobStepID.quit, JobStepID.remove, JobStepID.reopen]
        case .uninstall:
            return [JobStepID.quit, JobStepID.remove, JobStepID.files]
        }
    }
}
