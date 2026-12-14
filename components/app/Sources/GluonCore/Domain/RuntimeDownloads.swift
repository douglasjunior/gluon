import Foundation
import GluonKit

/// Where a runtime download started from Home or Settings stands (ADR 0057).
public enum RuntimeDownloadState: Equatable, Sendable {
    /// Claimed, before the first byte: Rosetta is being checked or installed.
    case preparing
    case running(RuntimeInstallPhase)
    case failed(RuntimeInstallFailure)

    /// A download holds the runtime: its buttons are off, and a second request joins it.
    public var isBusy: Bool {
        if case .failed = self { return false }
        return true
    }
}

/// The downloads of every runtime, one at a time per runtime. A request claims the runtime before anything that can
/// wait (`claim`), so a second request made meanwhile joins the first instead of starting another, and a failure stays
/// until the next request or a finished install replaces it.
public struct RuntimeDownloads: Equatable, Sendable {
    /// How a claimed download ended.
    public enum Outcome: Equatable, Sendable {
        case installed
        case cancelled
        case failed(RuntimeInstallFailure)
    }

    private var states: [WineVariant: RuntimeDownloadState] = [:]

    public init() {}

    public subscript(variant: WineVariant) -> RuntimeDownloadState? { states[variant] }

    public func isBusy(_ variant: WineVariant) -> Bool { states[variant]?.isBusy ?? false }

    /// Takes the runtime for a new download; false when one already holds it.
    public mutating func claim(_ variant: WineVariant) -> Bool {
        guard !isBusy(variant) else { return false }
        states[variant] = .preparing
        return true
    }

    /// The claimed download reached `phase`; ignored once it has ended.
    public mutating func advance(_ variant: WineVariant, to phase: RuntimeInstallPhase) {
        guard isBusy(variant) else { return }
        states[variant] = .running(phase)
    }

    /// A request that could not start: the failure shows without claiming the runtime.
    public mutating func refuse(_ variant: WineVariant, _ failure: RuntimeInstallFailure) {
        guard !isBusy(variant) else { return }
        states[variant] = .failed(failure)
    }

    /// Ends the claimed download: an install or a cancellation leaves nothing to show, a failure stays.
    public mutating func finish(_ variant: WineVariant, _ outcome: Outcome) {
        switch outcome {
        case .installed, .cancelled: states[variant] = nil
        case .failed(let failure): states[variant] = .failed(failure)
        }
    }
}
