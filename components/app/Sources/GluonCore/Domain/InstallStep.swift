import Foundation

/// The install steps the flow reports to its caller (numbers as printed by `gluon-setup install-steam`).
public enum InstallStep: Int, Comparable {
    case legacyCompat = 1, register = 2, enabler = 3, setDefault = 4

    public static func < (lhs: InstallStep, rhs: InstallStep) -> Bool { lhs.rawValue < rhs.rawValue }
}
