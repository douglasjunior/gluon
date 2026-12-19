import Foundation

/// What loading the runtime catalog gave: the verified catalog, if any, and the failure met on the way, if any. A
/// failure next to a catalog means the cached catalog stands in for one that could not be fetched or trusted.
public struct CatalogLoad: Equatable, Sendable {
    public var catalog: RuntimeCatalog?
    public var failure: CatalogFailure?

    public init(catalog: RuntimeCatalog?, failure: CatalogFailure?) {
        self.catalog = catalog
        self.failure = failure
    }
}

/// Gets the runtime catalog Gluon.app installs runtimes from (ADR 0057): the one the latest runtime release publishes
/// (ADR 0062), checked against the embedded key (`CatalogPublicKey.embedded`) and the highest sequence accepted before,
/// then cached; or, in development, a local file named by `GLUON_RUNTIME_CATALOG` with its `.sig` next to it, checked
/// against the embedded key or `GLUON_RUNTIME_CATALOG_KEY`. A local catalog is neither cached nor counted for rollback,
/// so a development catalog never changes what the published one must beat.
public struct RuntimeCatalogLoader: Sendable {
    /// The release that holds the published catalog: the tag `runtime-catalog`, whose assets CI replaces.
    public static let publishedCatalog =
        URL(string: "https://github.com/douglasjunior/gluon/releases/download/runtime-catalog/runtimes.json")!

    public enum Source: Equatable, Sendable {
        case published
        case localFile(URL)
    }

    public var source: Source
    /// Base64 of the Ed25519 public key signatures are checked with.
    public var publicKey: String
    public var cache: RuntimeCatalogCache
    /// Fetches a URL's body; injectable so tests need no network.
    public var fetch: @Sendable (URL) async throws -> Data = { try await FileDownloader.data(from: $0) }

    public init(source: Source, publicKey: String, cache: RuntimeCatalogCache) {
        self.source = source
        self.publicKey = publicKey
        self.cache = cache
    }

    /// The loader the environment asks for: the published catalog with the embedded key, unless `GLUON_RUNTIME_CATALOG`
    /// names a local one (whose key `GLUON_RUNTIME_CATALOG_KEY` may replace).
    public static func make(paths: Paths,
                            env: [String: String] = ProcessInfo.processInfo.environment) -> RuntimeCatalogLoader {
        let cache = RuntimeCatalogCache(paths: paths)
        guard let file = env[AppEnvKey.runtimeCatalog], !file.isEmpty else {
            return RuntimeCatalogLoader(source: .published, publicKey: CatalogPublicKey.embedded, cache: cache)
        }
        let key = env[AppEnvKey.runtimeCatalogKey].flatMap { $0.isEmpty ? nil : $0 } ?? CatalogPublicKey.embedded
        return RuntimeCatalogLoader(source: .localFile(URL(fileURLWithPath: file)), publicKey: key, cache: cache)
    }

    /// The catalog at hand without the network: the cached one, verified again, or the local file.
    public func cached() -> CatalogLoad {
        switch source {
        case .published:
            guard let signed = cache.read() else { return CatalogLoad(catalog: nil, failure: nil) }
            return accept(signed, notBelow: cache.highestSequence())
        case .localFile(let file):
            do {
                return accept(try SignedCatalog(catalog: Data(contentsOf: file),
                                                signature: Data(contentsOf: Self.signatureFile(of: file))),
                              notBelow: nil)
            } catch {
                return CatalogLoad(catalog: nil, failure: .unreachable(SetupError(wrapping: error).message))
            }
        }
    }

    /// The newest catalog: the published one, fetched and verified, then cached. When it cannot be fetched or
    /// trusted, the cached catalog stands in, next to the failure.
    public func refresh() async -> CatalogLoad {
        guard source == .published else { return cached() }
        let signed: SignedCatalog
        do {
            signed = SignedCatalog(catalog: try await fetch(Self.publishedCatalog),
                                   signature: try await fetch(Self.signatureFile(of: Self.publishedCatalog)))
        } catch {
            return fallBack(.unreachable(error.localizedDescription))
        }
        let fetched = accept(signed, notBelow: cache.highestSequence())
        guard let catalog = fetched.catalog else { return fallBack(fetched.failure ?? .badSignature) }
        do {
            try cache.store(signed, sequence: catalog.sequence)
        } catch {
            return CatalogLoad(catalog: catalog, failure: error as? CatalogFailure ?? .storage("\(error)"))
        }
        return CatalogLoad(catalog: catalog, failure: nil)
    }

    private func fallBack(_ failure: CatalogFailure) -> CatalogLoad {
        CatalogLoad(catalog: cached().catalog, failure: failure)
    }

    private func accept(_ signed: SignedCatalog, notBelow highest: Int64?) -> CatalogLoad {
        do {
            let catalog = try signed.verified(by: CatalogPublicKey(base64: publicKey), notBelow: highest)
            return CatalogLoad(catalog: catalog, failure: nil)
        } catch {
            return CatalogLoad(catalog: nil, failure: error as? CatalogFailure ?? .malformed("\(error)"))
        }
    }

    /// A catalog's detached signature: the same name with `.sig` appended.
    static func signatureFile(of catalog: URL) -> URL {
        catalog.deletingLastPathComponent().appendingPathComponent(catalog.lastPathComponent + ".sig")
    }
}
