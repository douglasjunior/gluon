import Foundation

/// The runtime catalog kept on disk in `Paths.catalogDir` (ADR 0057): the last verified catalog with its signature,
/// for use offline, and the highest catalog sequence ever accepted, for rollback protection. The cached catalog is
/// re-verified whenever it is read (`RuntimeCatalogLoader`), so a changed file is never trusted.
public struct RuntimeCatalogCache: Sendable {
    private static let sequenceFileName = "highest-sequence"

    public var dir: URL

    public init(paths: Paths) { dir = paths.catalogDir }

    private var catalogFile: URL { dir.appendingPathComponent(RuntimeCatalog.fileName) }
    private var signatureFile: URL { dir.appendingPathComponent(RuntimeCatalog.signatureFileName) }
    private var sequenceFile: URL { dir.appendingPathComponent(Self.sequenceFileName) }

    /// The cached catalog and signature; nil unless both are there and readable.
    public func read() -> SignedCatalog? {
        guard let catalog = try? Data(contentsOf: catalogFile),
              let signature = try? Data(contentsOf: signatureFile) else { return nil }
        return SignedCatalog(catalog: catalog, signature: signature)
    }

    /// The highest sequence accepted so far; nil when none was, or its file is unreadable.
    public func highestSequence() -> Int64? {
        guard let data = try? Data(contentsOf: sequenceFile), let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        return Int64(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Keeps a verified catalog and raises the highest accepted sequence to its own. Each file is replaced
    /// atomically; throws `CatalogFailure.storage`.
    public func store(_ signed: SignedCatalog, sequence: Int64) throws {
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try signed.catalog.write(to: catalogFile, options: .atomic)
            try signed.signature.write(to: signatureFile, options: .atomic)
            let highest = max(sequence, highestSequence() ?? sequence)
            try Data("\(highest)\n".utf8).write(to: sequenceFile, options: .atomic)
        } catch {
            throw CatalogFailure.storage(SetupError(wrapping: error).message)
        }
    }
}
