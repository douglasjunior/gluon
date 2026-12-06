import Foundation

/// A game that runs with Gluon, as listed on the Home screen.
public struct GameEntry: Identifiable, Equatable {
    public var id: String
    public var name: String
    public var lastPlayed: Date?
    public var sizeOnDisk: Int64?
    public var isDefault: Bool

    public init(id: String, name: String, lastPlayed: Date?, sizeOnDisk: Int64?, isDefault: Bool) {
        self.id = id
        self.name = name
        self.lastPlayed = lastPlayed
        self.sizeOnDisk = sizeOnDisk
        self.isDefault = isDefault
    }
}
