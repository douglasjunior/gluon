import Foundation

/// Which job the progress screen runs: the Steam install, or one of the two ways of taking Gluon out again.
public enum JobKind: Equatable {
    case install, restore, uninstall

    /// True for the jobs that undo the install (restore Steam, uninstall Gluon).
    public var isRemoval: Bool { self != .install }
}

/// One row of the progress screen, before it has started.
public struct JobStep: Equatable {
    public let id: String
    public let title: String
    public let detail: String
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

/// Pure description of what each job shows: its title and its ordered rows. No UI, no side effects.
public enum SetupJobPlan {
    public static func title(for kind: JobKind) -> String {
        switch kind {
        case .install: return L("Setting up Gluon")
        case .restore: return L("Restoring Steam")
        case .uninstall: return L("Removing Gluon")
        }
    }

    public static func steps(for kind: JobKind, setDefault: Bool) -> [JobStep] {
        let waiting = L("Waiting")
        func step(_ id: String, _ title: String, detail: String? = nil) -> JobStep {
            JobStep(id: id, title: title, detail: detail ?? waiting)
        }
        let quit = step(JobStepID.quit, L("Quit Steam"))
        let reopen = step(JobStepID.reopen, L("Reopen Steam"))
        let remove = step(JobStepID.remove, L("Remove Gluon from Steam"))

        switch kind {
        case .install:
            var steps = [quit,
                         step(JobStepID.register, L("Connect Gluon to Steam")),
                         step(JobStepID.enabler, L("Prepare the Steam app"))]
            if setDefault {
                steps.append(step(JobStepID.setDefault, L("Use Gluon for Windows games"),
                                  detail: L("Windows-only games")))
            }
            return steps + [reopen]
        case .restore:
            return [quit, remove, reopen]
        case .uninstall:
            return [quit, remove, step(JobStepID.files, L("Remove Gluon's files"))]
        }
    }
}
