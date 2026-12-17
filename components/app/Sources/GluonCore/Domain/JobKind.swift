/// Which job the progress screen runs: one of the two ways of setting Gluon up (installing it into Steam, or trying
/// it out by opening Steam with it), or one of the two ways of taking it out again.
public enum JobKind: Equatable {
    case install, tryOut, restore, uninstall

    /// True for the jobs that set Gluon up: they get the chosen runtime first.
    public var isSetup: Bool { self == .install || self == .tryOut }

    /// True for the jobs that undo the setup (restore Steam, uninstall Gluon).
    public var isRemoval: Bool { !isSetup }
}
