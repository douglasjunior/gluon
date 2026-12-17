import GluonCore
import GluonKit

/// One row of the progress screen, before it has started.
struct JobStep: Equatable {
    let id: String
    let title: String
    let detail: String
}

extension SetupJobPlan {
    static func title(for kind: JobKind) -> String {
        switch kind {
        case .install, .tryOut: return L("Setting up Gluon")
        case .restore: return L("Restoring Steam")
        case .uninstall: return L("Removing Gluon")
        }
    }

    static func steps(for kind: JobKind, setDefault: Bool, variant: WineVariant) -> [JobStep] {
        let waiting = L("Waiting")
        return stepIDs(for: kind, setDefault: setDefault).map { id in
            switch id {
            case JobStepID.runtime: return JobStep(id: id, title: L("Get %@", variant.title), detail: waiting)
            case JobStepID.quit: return JobStep(id: id, title: L("Quit Steam"), detail: waiting)
            case JobStepID.legacyCompat:
                return JobStep(id: id, title: L("Get Steam's compatibility files"), detail: waiting)
            case JobStepID.register: return JobStep(id: id, title: L("Connect Gluon to Steam"), detail: waiting)
            case JobStepID.enabler: return JobStep(id: id, title: L("Prepare the Steam app"), detail: waiting)
            case JobStepID.setDefault:
                return JobStep(id: id, title: L("Use Gluon for Windows games"), detail: L("Windows-only games"))
            case JobStepID.reopen: return JobStep(id: id, title: L("Reopen Steam"), detail: waiting)
            case JobStepID.openTryOut: return JobStep(id: id, title: L("Open Steam with Gluon"), detail: waiting)
            case JobStepID.remove: return JobStep(id: id, title: L("Remove Gluon from Steam"), detail: waiting)
            case JobStepID.files: return JobStep(id: id, title: L("Remove Gluon's files"), detail: waiting)
            default: return JobStep(id: id, title: id, detail: waiting)
            }
        }
    }
}
