import Foundation

/// The steps a setup flow reports to its caller, in order: an install goes from `legacyCompat` to `setDefault`, a
/// try-out from `legacyCompat` to `openSteam`.
public enum InstallStep: Int, Comparable {
    case legacyCompat = 1, register = 2, enabler = 3, setDefault = 4, openSteam = 5

    public static func < (lhs: InstallStep, rhs: InstallStep) -> Bool { lhs.rawValue < rhs.rawValue }
}
