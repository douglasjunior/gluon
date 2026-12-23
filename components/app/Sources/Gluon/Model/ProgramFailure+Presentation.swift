import GluonCore

/// The words of the sheet shown when a program did not open.
extension ProgramFailure {
    var heading: String { L("%@ did not open", programTitle) }

    var message: String { L("Gluon could not open it in this game's Windows. The log has the details.") }
}
