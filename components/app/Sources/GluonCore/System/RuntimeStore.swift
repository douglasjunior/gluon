import Foundation
import GluonKit

/// The runtimes installed under `runtimes/` (ADR 0057): which are there, what they record, and removing or linking
/// one. Installing from the catalog is `RuntimeInstaller`'s.
public struct RuntimeStore: Sendable {
    public var paths: Paths

    public init(paths: Paths = Paths()) { self.paths = paths }

    /// The runtime of `variant`, when its folder holds a runtime marked as that variant.
    public func installed(_ variant: WineVariant) -> InstalledRuntime? {
        let dir = paths.runtimeDir(variant)
        guard let marker = Self.marker(at: dir), marker.variant == variant else { return nil }
        return InstalledRuntime(variant: variant, hash: marker.hash, isLinked: dir.isSymlink)
    }

    public func installedRuntimes() -> [InstalledRuntime] { WineVariant.allCases.compactMap(installed) }

    public func status(of variant: WineVariant, in catalog: RuntimeCatalog?) -> RuntimeStatus {
        RuntimeStatus.of(installed(variant), release: catalog?.release(for: variant))
    }

    /// Removes the runtime (only the link, for a linked one). Throws `RuntimeInstallFailure.inUse` while a game runs
    /// on it.
    public func remove(_ variant: WineVariant) throws {
        let dir = paths.runtimeDir(variant)
        guard dir.entryExists else { return }
        let lock = try lockInstalled(variant)
        defer { withExtendedLifetime(lock) {} }
        do { try FileManager.default.removeItem(at: dir) } catch { throw SetupError(wrapping: error) }
    }

    /// Takes the installed runtime's lock for its replacement or removal, without waiting; nil when no runtime is
    /// installed, so there is nothing a game could run on. Throws `RuntimeInstallFailure.inUse` while a game runs on
    /// it, or `other` when the lock cannot be taken.
    public func lockInstalled(_ variant: WineVariant) throws -> RuntimeLock? {
        guard installed(variant) != nil else { return nil }
        do {
            return try RuntimeLock(runtime: paths.runtimeDir(variant).path, mode: .exclusive)
        } catch RuntimeLock.Failure.busy {
            throw RuntimeInstallFailure.inUse(variant)
        } catch {
            throw RuntimeInstallFailure.other("\(error)")
        }
    }

    /// Development: makes `runtimes/<variant>` a link to a runtime built in the checkout, replacing what was there.
    public func link(_ variant: WineVariant, to dir: URL) throws {
        guard Self.marker(at: dir)?.variant == variant else {
            throw SetupError("\(dir.path) is not a \(variant.rawValue) runtime")
        }
        let destination = paths.runtimeDir(variant)
        guard destination.symlinkDestination != dir.path else { return }
        let fileManager = FileManager.default
        do {
            try fileManager.createDirectory(at: paths.runtimesDir, withIntermediateDirectories: true)
            if destination.entryExists { try fileManager.removeItem(at: destination) }
            try fileManager.createSymbolicLink(atPath: destination.path, withDestinationPath: dir.path)
        } catch { throw SetupError(wrapping: error) }
    }

    /// Bytes the runtime takes on disk; nil for a linked one, whose files belong to the checkout.
    public func diskUsage(of variant: WineVariant) -> Int64? {
        let dir = paths.runtimeDir(variant)
        guard !dir.isSymlink, let files = FileManager.default.enumerator(
            at: dir, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) else { return nil }
        var total: Int64 = 0
        for case let file as URL in files {
            total += Int64((try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?
                .totalFileAllocatedSize ?? 0)
        }
        return total
    }

    // MARK: Markers

    /// What a runtime folder records; a folder without a variant is no runtime, so a wrong archive or folder is
    /// refused.
    static func marker(at runtime: URL) -> RuntimeMarker? { RuntimeMarker.read(at: runtime.path) }
}
