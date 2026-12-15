import XCTest
import GluonKit
@testable import GluonCore

/// The catalog as CI makes it, checked by the app's own verifier: scripts/runtime-artifact.sh writes runtimes.json,
/// scripts/sign-catalog.sh makes a key pair and signs it, and `SignedCatalog` must accept the result. Everything runs in
/// a temp directory; `--from-dir` stands in for the published releases, so nothing touches the network.
final class CatalogSigningScriptTests: XCTestCase {
    private let fm = FileManager.default
    private var work = URL(fileURLWithPath: "/")
    /// The checkout this test file belongs to.
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private let cxHash = String(repeating: "c", count: 64)
    private let arm64Hash = String(repeating: "d", count: 64)

    override func setUpWithError() throws {
        work = fm.temporaryDirectory.appendingPathComponent("gluon-catalog-script-" + UUID().uuidString)
            .resolvingSymlinksInPath()
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
    }

    override func tearDown() { try? fm.removeItem(at: work) }

    /// Runs a script of the checkout, its stdout into `stdout` when given; the swift compiler's caches stay in the
    /// temp directory.
    @discardableResult
    private func script(_ name: String, _ arguments: [String], env: [String: String] = [:],
                        stdout: URL? = nil) async throws -> ProcessResult {
        let path = root.appendingPathComponent("scripts/\(name)").path
        var environment = env
        environment["TMPDIR"] = work.path
        environment["CLANG_MODULE_CACHE_PATH"] = work.appendingPathComponent("module-cache").path
        environment["GITHUB_REPOSITORY"] = "douglasjunior/gluon"
        environment["OUT"] = stdout?.path ?? "/dev/stdout"
        return try await ProcessRunner.run("/bin/bash", ["-c", #"exec "$@" >"$OUT""#, "bash", path] + arguments,
                                           env: environment, timeout: 600)
    }

    /// Two archives as `pack` leaves them, each with its `.sha256`.
    private func writeArchives() throws -> URL {
        let dir = work.appendingPathComponent("releases")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for (variant, hash) in [("cx", cxHash), ("arm64", arm64Hash)] {
            let name = "gluon-runtime-\(variant)-\(hash).tar.xz"
            let bytes = Data("archive of \(variant)".utf8)
            try bytes.write(to: dir.appendingPathComponent(name))
            try Data("\(Hashing.sha256Hex(bytes))  \(name)\n".utf8).write(to: dir.appendingPathComponent(name + ".sha256"))
        }
        return dir
    }

    func testKeygenSignAndVerifyRoundTripThroughTheAppsVerifier() async throws {
        let seed = work.appendingPathComponent("seed")
        let keygen = try await script("sign-catalog.sh", ["keygen", seed.path])
        XCTAssertTrue(keygen.ok, keygen.output)
        let publicKey = keygen.output.trimmingCharacters(in: .whitespacesAndNewlines)
        let mode = try fm.attributesOfItem(atPath: seed.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600, "the private seed is readable by its owner only")
        let again = try await script("sign-catalog.sh", ["keygen", seed.path])
        XCTAssertFalse(again.ok, "an existing key is never replaced")

        let catalog = work.appendingPathComponent("runtimes.json")
        let written = try await script("runtime-artifact.sh", [
            "runtimes-json", "--runtime-format", "\(RuntimeMarker.format)", "--sequence", "1765700000",
            "cx=\(cxHash)", "arm64=\(arm64Hash)", "--from-dir", try writeArchives().path,
        ], stdout: catalog)
        XCTAssertTrue(written.ok, written.output)

        let key = try String(contentsOf: seed, encoding: .utf8)
        let signed = try await script("sign-catalog.sh", ["sign", catalog.path],
                                      env: ["GLUON_CATALOG_SIGNING_KEY": key])
        XCTAssertTrue(signed.ok, signed.output)
        let verified = try await script("sign-catalog.sh", ["verify", catalog.path, publicKey])
        XCTAssertTrue(verified.ok, verified.output)

        let accepted = try SignedCatalog(catalog: Data(contentsOf: catalog),
                                         signature: Data(contentsOf: catalog.appendingPathExtension("sig")))
            .verified(by: CatalogPublicKey(base64: publicKey), notBelow: nil)
        XCTAssertEqual(accepted.sequence, 1_765_700_000)
        let cx = try XCTUnwrap(accepted.release(for: .cx), "a runtime of this app's format")
        XCTAssertEqual(cx.hash, cxHash)
        XCTAssertEqual(cx.size, Int64("archive of cx".utf8.count))
        XCTAssertEqual(cx.url.absoluteString, "https://github.com/douglasjunior/gluon/releases/download/"
            + "runtime-cx-\(cxHash.prefix(12))/gluon-runtime-cx-\(cxHash).tar.xz")
        XCTAssertEqual(accepted.release(for: .arm64)?.hash, arm64Hash)

        var tampered = try Data(contentsOf: catalog)
        tampered[tampered.startIndex] = UInt8(ascii: " ")
        try tampered.write(to: catalog)
        let refused = try await script("sign-catalog.sh", ["verify", catalog.path, publicKey])
        XCTAssertFalse(refused.ok, "a changed byte breaks the signature")
    }

    func testSigningNeedsTheKeyAndTheCatalogNeedsItsNumbers() async throws {
        let catalog = work.appendingPathComponent("runtimes.json")
        try Data("{}".utf8).write(to: catalog)
        let unsigned = try await script("sign-catalog.sh", ["sign", catalog.path])
        XCTAssertFalse(unsigned.ok)
        XCTAssertFalse(fm.fileExists(atPath: catalog.path + ".sig"))
        let badKey = try await script("sign-catalog.sh", ["sign", catalog.path],
                                      env: ["GLUON_CATALOG_SIGNING_KEY": "c2hvcnQ="])
        XCTAssertFalse(badKey.ok, "a key that is not a 32-byte seed")
        let noSequence = try await script("runtime-artifact.sh", ["runtimes-json", "--runtime-format", "4",
                                                                  "cx=\(cxHash)", "--from-dir", work.path])
        XCTAssertFalse(noSequence.ok)
    }
}
