/// The running Steam, as the enabler reports it against its reference: the newest Steam build this Gluon was tested on.
public enum SteamBuild: Equatable {
    /// The running Steam is that build.
    case tested(String)
    /// Any other; the enabler tries the reference on it.
    case untested(reference: String)
    /// The enabler could not read the binary's UUID, so it cannot tell which of the two it is.
    case unidentified
}
