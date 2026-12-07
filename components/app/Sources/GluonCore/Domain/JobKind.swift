/// Which job the progress screen runs: the Steam install, or one of the two ways of taking Gluon out again.
public enum JobKind: Equatable {
    case install, restore, uninstall

    /// True for the jobs that undo the install (restore Steam, uninstall Gluon).
    public var isRemoval: Bool { self != .install }
}
