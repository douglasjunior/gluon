import Foundation

public enum CheckStatus: Equatable {
    case waiting, checking, ok, needsAction, failed
}

/// One row of the "Check your Mac" screen.
public struct CheckItem: Identifiable, Equatable {
    public enum Kind: String, CaseIterable {
        case chip, macos, rosetta, steam, space
    }

    public var id: Kind
    public var status: CheckStatus
    public var detail: String
    public var required = true

    public init(id: Kind, status: CheckStatus, detail: String, required: Bool = true) {
        self.id = id
        self.status = status
        self.detail = detail
        self.required = required
    }
}
