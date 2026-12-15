import XCTest
@testable import GluonCore

/// RuntimeCatalogLoader against a temp home and a fake network: fetching, caching, re-verifying the cache, offline
/// use, rollback protection and the development override.
final class RuntimeCatalogLoaderTests: XCTestCase {
    private let fm = FileManager.default
    private let signer = TestCatalogKey()
    private var home = URL(fileURLWithPath: "/")
    private var paths: Paths { Paths(home: home) }

    override func setUpWithError() throws {
        home = fm.temporaryDirectory.appendingPathComponent("gluon-catalog-" + UUID().uuidString)
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDown() { try? fm.removeItem(at: home) }

    /// A loader of the published catalog whose network serves `signed`, or fails when it is nil.
    private func loader(serving signed: SignedCatalog?) -> RuntimeCatalogLoader {
        var loader = RuntimeCatalogLoader(source: .published, publicKey: signer.publicKeyBase64,
                                          cache: RuntimeCatalogCache(paths: paths))
        loader.fetch = { url in
            guard let signed else { throw URLError(.notConnectedToInternet) }
            switch url {
            case RuntimeCatalogLoader.publishedCatalog: return signed.catalog
            case RuntimeCatalogLoader.signatureFile(of: RuntimeCatalogLoader.publishedCatalog): return signed.signature
            default: throw URLError(.badURL)
            }
        }
        return loader
    }

    private var cache: RuntimeCatalogCache { RuntimeCatalogCache(paths: paths) }

    func testTheSignatureIsFetchedNextToTheCatalog() {
        XCTAssertEqual(RuntimeCatalogLoader.signatureFile(of: RuntimeCatalogLoader.publishedCatalog).absoluteString,
                       "https://github.com/douglasjunior/gluon/releases/download/runtime-catalog/runtimes.json.sig")
    }

    func testAFetchedCatalogIsCachedWithItsSequence() async throws {
        let signed = try signer.signed(sequence: 100)
        let load = await loader(serving: signed).refresh()
        XCTAssertEqual(load.catalog?.sequence, 100)
        XCTAssertNil(load.failure)
        XCTAssertEqual(cache.read(), signed)
        XCTAssertEqual(cache.highestSequence(), 100)
        XCTAssertEqual(loader(serving: nil).cached().catalog?.sequence, 100)
    }

    func testOfflineTheVerifiedCacheStandsIn() async throws {
        _ = await loader(serving: try signer.signed(sequence: 100)).refresh()
        let load = await loader(serving: nil).refresh()
        XCTAssertEqual(load.catalog?.sequence, 100)
        guard case .unreachable? = load.failure else { return XCTFail("\(String(describing: load.failure))") }
    }

    func testOfflineWithoutACacheThereIsNoCatalog() async {
        let load = await loader(serving: nil).refresh()
        XCTAssertNil(load.catalog)
        guard case .unreachable? = load.failure else { return XCTFail("\(String(describing: load.failure))") }
        XCTAssertEqual(loader(serving: nil).cached(), CatalogLoad(catalog: nil, failure: nil), "nothing cached")
    }

    func testTheCacheIsVerifiedAgainWhenRead() async throws {
        _ = await loader(serving: try signer.signed(sequence: 100)).refresh()
        let file = paths.catalogDir.appendingPathComponent("runtimes.json")
        let tampered = try Data(contentsOf: file).replacingOccurrences(of: "100", with: "999")
        try tampered.write(to: file)
        XCTAssertEqual(loader(serving: nil).cached(), CatalogLoad(catalog: nil, failure: .badSignature))
        let offline = await loader(serving: nil).refresh()
        XCTAssertNil(offline.catalog, "a changed cache is never trusted")
    }

    func testACachedCatalogSignedByAnotherKeyIsNotTrusted() async throws {
        try cache.store(try TestCatalogKey().signed(sequence: 5), sequence: 5)
        XCTAssertEqual(loader(serving: nil).cached(), CatalogLoad(catalog: nil, failure: .badSignature))
    }

    func testAnOlderCatalogIsARollbackAndTheCacheStays() async throws {
        _ = await loader(serving: try signer.signed(sequence: 100)).refresh()
        let load = await loader(serving: try signer.signed(sequence: 99)).refresh()
        XCTAssertEqual(load.failure, .rollback(sequence: 99, highest: 100))
        XCTAssertEqual(load.catalog?.sequence, 100, "the cached catalog stands in")
        XCTAssertEqual(cache.highestSequence(), 100)
    }

    func testTheSameCatalogAgainIsAccepted() async throws {
        let signed = try signer.signed(sequence: 100)
        _ = await loader(serving: signed).refresh()
        let again = await loader(serving: signed).refresh()
        XCTAssertEqual(again, CatalogLoad(catalog: try signed.verified(by: signer.publicKey, notBelow: nil),
                                          failure: nil))
    }

    func testRollbackProtectionOutlivesALostCache() async throws {
        _ = await loader(serving: try signer.signed(sequence: 100)).refresh()
        try fm.removeItem(at: paths.catalogDir.appendingPathComponent("runtimes.json"))
        let load = await loader(serving: try signer.signed(sequence: 50)).refresh()
        XCTAssertEqual(load, CatalogLoad(catalog: nil, failure: .rollback(sequence: 50, highest: 100)))
    }

    func testABadlySignedFetchKeepsTheCache() async throws {
        _ = await loader(serving: try signer.signed(sequence: 100)).refresh()
        let load = await loader(serving: try TestCatalogKey().signed(sequence: 200)).refresh()
        XCTAssertEqual(load.failure, .badSignature)
        XCTAssertEqual(load.catalog?.sequence, 100)
        XCTAssertEqual(cache.highestSequence(), 100)
    }

    func testAMissingOrMalformedEmbeddedKeyTrustsNothing() async throws {
        var keyless = loader(serving: try signer.signed(sequence: 1))
        keyless.publicKey = ""
        let load = await keyless.refresh()
        XCTAssertEqual(load, CatalogLoad(catalog: nil, failure: .badKey))
        XCTAssertNil(cache.read(), "nothing unverified is cached")
    }

    // MARK: Development override

    /// A local catalog file with its `.sig`, signed by `key`.
    private func localCatalog(signedBy key: TestCatalogKey, sequence: Int64) throws -> URL {
        let file = home.appendingPathComponent("dev/runtimes.json")
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let signed = try key.signed(sequence: sequence)
        try signed.catalog.write(to: file)
        try signed.signature.write(to: file.appendingPathExtension("sig"))
        return file
    }

    func testTheEnvironmentPicksTheSourceAndTheKey() {
        let published = RuntimeCatalogLoader.make(paths: paths, env: [AppEnvKey.runtimeCatalogKey: "ignored"])
        XCTAssertEqual(published.source, .published)
        XCTAssertEqual(published.publicKey, CatalogPublicKey.embedded, "the key override needs a local catalog")
        let local = RuntimeCatalogLoader.make(paths: paths, env: [AppEnvKey.runtimeCatalog: "/dev/runtimes.json"])
        XCTAssertEqual(local.source, .localFile(URL(fileURLWithPath: "/dev/runtimes.json")))
        XCTAssertEqual(local.publicKey, CatalogPublicKey.embedded)
        XCTAssertEqual(RuntimeCatalogLoader.make(paths: paths, env: [AppEnvKey.runtimeCatalog: ""]).source, .published)
    }

    func testALocalCatalogIsVerifiedWithTheDevelopmentKeyAndChangesNoState() async throws {
        let developer = TestCatalogKey()
        let file = try localCatalog(signedBy: developer, sequence: 9_999_999_999)
        let env = [AppEnvKey.runtimeCatalog: file.path, AppEnvKey.runtimeCatalogKey: developer.publicKeyBase64]
        let load = await RuntimeCatalogLoader.make(paths: paths, env: env).refresh()
        XCTAssertEqual(load.catalog?.sequence, 9_999_999_999)
        XCTAssertNil(load.failure)
        XCTAssertNil(cache.read(), "a local catalog is not cached")
        XCTAssertNil(cache.highestSequence(), "nor does it raise what the published catalog must beat")
        let wrongKey = [AppEnvKey.runtimeCatalog: file.path, AppEnvKey.runtimeCatalogKey: signer.publicKeyBase64]
        XCTAssertEqual(RuntimeCatalogLoader.make(paths: paths, env: wrongKey).cached(),
                       CatalogLoad(catalog: nil, failure: .badSignature))
    }

    func testALocalCatalogWithoutItsSignatureIsRefused() throws {
        let file = try localCatalog(signedBy: signer, sequence: 1)
        try fm.removeItem(at: file.appendingPathExtension("sig"))
        var local = RuntimeCatalogLoader(source: .localFile(file), publicKey: signer.publicKeyBase64, cache: cache)
        local.fetch = { _ in XCTFail("a local catalog needs no network"); return Data() }
        let load = local.cached()
        XCTAssertNil(load.catalog)
        guard case .unreachable? = load.failure else { return XCTFail("\(String(describing: load.failure))") }
    }
}

private extension Data {
    func replacingOccurrences(of target: String, with replacement: String) -> Data {
        Data(String(decoding: self, as: UTF8.self).replacingOccurrences(of: target, with: replacement).utf8)
    }
}
