import GluonCore
import GluonKit

/// What the app tells the user when a runtime did not install, with what to do about it.
extension RuntimeInstallFailure {
    var message: String {
        switch self {
        case let .noSpace(needed, available):
            return L("""
            Not enough free space: the runtime needs about %@ and %@ is free. Free up some space and try again.
            """, RuntimeSize.text(needed), RuntimeSize.text(available))
        case .network:
            return L("The download did not finish. Check your internet connection and try again.")
        case .checksumMismatch:
            return L("The download arrived damaged, so Gluon did not install it. Try again.")
        case .unpackFailed:
            return L("Gluon could not unpack the download. Try again. If it keeps happening, report a bug.")
        case .inUse(let variant):
            return L("Close the game running with %@ first.", variant.title)
        case .noCatalog:
            return L("This copy of Gluon cannot download it. Download Gluon again and replace this copy.")
        case .rosettaMissing:
            return L("""
            Rosetta did not install, and this runtime needs it. Try again and enter your Mac password when asked.
            """)
        case .other:
            return L("Something went wrong. Try again. If it keeps happening, report a bug.")
        }
    }

    /// Whether trying the same download again can help: a running game has to be closed first.
    var canRetry: Bool { self != .noCatalog && !isInUse }

    private var isInUse: Bool {
        if case .inUse = self { return true }
        return false
    }
}
