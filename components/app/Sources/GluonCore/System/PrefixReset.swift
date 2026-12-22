import Foundation
import GluonKit

/// Resets a game's Windows by moving its Wine prefixes to the Trash, so the next start from Steam builds a new one
/// as on the first run (ADR 0070). Nothing is deleted.
///
/// Only the prefixes go: the active one, the other variants' parked ones and a half-made one (`PrefixSlots`). The
/// rest of Steam's `compatdata/<appid>` folder is Steam's own, and everything Gluon keeps about the game stays:
/// `games/<appid>.json` holds the user's choices and what was learned from the game's install, none of it from the
/// prefix, and the caches under `~/Library/Caches/gluon` (the D3D12 scan of the install, DXMT's shader cache, the
/// generated FEX options) are rebuilt from the install or valid for any prefix.
public struct PrefixReset {
    /// Moves one item to the Trash; replaced in tests.
    public typealias Trash = (URL) throws -> Void

    private let trash: Trash

    public init(trash: @escaping Trash = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) {
        self.trash = trash
    }

    /// The prefixes of the game whose Steam data folder is `compatData`, the active one last, so a failure part-way
    /// leaves the active prefix whole.
    public func prefixes(in compatData: URL) -> [URL] {
        PrefixSlots.paths(in: compatData.path).filter(FileSystem.entryExists)
            .map { compatData.appendingPathComponent(URL(fileURLWithPath: $0).lastPathComponent) }
    }

    /// Moves every prefix to the Trash and returns them. Stops at the first one that cannot move, with a
    /// `PrefixResetFailure` that says what had already moved.
    @discardableResult
    public func reset(compatData: URL) throws(PrefixResetFailure) -> [URL] {
        var moved: [URL] = []
        for prefix in prefixes(in: compatData) {
            do {
                try trash(prefix)
            } catch {
                throw PrefixResetFailure(moved: moved, stuck: prefix, reason: error)
            }
            moved.append(prefix)
        }
        return moved
    }
}
