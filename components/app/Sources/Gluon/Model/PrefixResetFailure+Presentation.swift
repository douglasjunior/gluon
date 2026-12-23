import GluonCore

/// The words of the Home note for a reset that failed.
extension PrefixResetFailure {
    func note(gameName: String) -> String {
        moved.isEmpty ? L("Gluon could not move %@'s Windows to the Trash. Nothing was changed.", gameName)
            : L("Gluon moved only part of %@'s Windows to the Trash. Put it back from the Trash, or reset again.",
                gameName)
    }
}
