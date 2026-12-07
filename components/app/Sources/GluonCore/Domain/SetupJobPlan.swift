/// Which job the progress screen runs: the Steam install, or one of the two ways of taking Gluon out again.
public enum JobKind: Equatable {
    case install, restore, uninstall

    /// True for the jobs that undo the install (restore Steam, uninstall Gluon).
    public var isRemoval: Bool { self != .install }
}

/// Stable ids of the progress rows; the view model advances rows by id.
public enum JobStepID {
    public static let quit = "quit"
    public static let register = "register"
    public static let enabler = "enabler"
    public static let setDefault = "default"
    public static let reopen = "reopen"
    public static let remove = "remove"
    public static let files = "files"
}

/// Pure ordered step plan for each job (presentation resolves localized titles/details).
public enum SetupJobPlan {
    public static func stepIDs(for kind: JobKind, setDefault: Bool) -> [String] {
        switch kind {
        case .install:
            var ids = [JobStepID.quit, JobStepID.register, JobStepID.enabler]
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
