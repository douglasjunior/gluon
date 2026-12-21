import CryptoKit
import Foundation
import GluonKit
import XCTest
@testable import GluonCore

/// The macOS every test runs on unless it names another: new enough for every runtime, so no test depends on the Mac
/// that runs it.
let testMacOS = OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)

func testFlow(_ setup: SteamSetup, autoYes: Bool = true, confirm: @escaping (String) -> Bool = { _ in false },
              openGptkPage: @escaping () async -> Void = {}) -> SetupFlow {
    var flow = SetupFlow(setup, autoYes: autoYes, confirm: confirm, openGptkPage: openGptkPage, macOS: testMacOS)
    flow.runtimes.signature = acceptingSignature()
    return flow
}

/// A signature check for `testTeamID` that accepts every runtime; tests of the check itself use their own.
func acceptingSignature() -> RuntimeSignatureVerifier {
    var signature = RuntimeSignatureVerifier(teamID: testTeamID)
    signature.run = { _, _ in ProcessResult(status: 0, output: "", timedOut: false) }
    return signature
}

/// A team id for tests that need a copy of Gluon able to check runtime signatures.
let testTeamID = "TESTTEAM01"

/// An installer for a test home whose signature check accepts every runtime; tests of the check itself replace it.
func testInstaller(paths: Paths) -> RuntimeInstaller {
    var installer = RuntimeInstaller(paths: paths)
    installer.macOS = testMacOS
    installer.freeSpace = { _ in Int64.max }
    installer.signature = acceptingSignature()
    return installer
}

/// A catalog signing key made for the test, and catalogs signed with it.
struct TestCatalogKey {
    let key = Curve25519.Signing.PrivateKey()

    var publicKeyBase64: String { key.publicKey.rawRepresentation.base64EncodedString() }
    var publicKey: CatalogPublicKey { get throws { try CatalogPublicKey(base64: publicKeyBase64) } }

    /// `runtimes.json` of the given sequence listing `cx`, with the given runtime format.
    static func catalogJSON(sequence: Int64, runtimeFormat: Int = RuntimeMarker.format) -> Data {
        let hash = String(repeating: "a", count: 64)
        return Data("""
        {"format":2,"sequence":\(sequence),"runtimes":{"cx":{"hash":"\(hash)",\
        "url":"https://example.invalid/gluon-runtime-cx.tar.xz","sha256":"\(hash)","size":10,\
        "runtimeFormat":\(runtimeFormat)}}}
        """.utf8)
    }

    /// `data` with its signature, as CI publishes it (base64 and a newline).
    func sign(_ data: Data) throws -> SignedCatalog {
        SignedCatalog(catalog: data, signature: Data((try key.signature(for: data).base64EncodedString() + "\n").utf8))
    }

    func signed(sequence: Int64, runtimeFormat: Int = RuntimeMarker.format) throws -> SignedCatalog {
        try sign(Self.catalogJSON(sequence: sequence, runtimeFormat: runtimeFormat))
    }
}

func testCLI(env: [String: String], paths: Paths, steamApp: String = SteamSetup.defaultSteamApp,
             out: @escaping (String) -> Void = { _ in }, err: @escaping (String) -> Void = { _ in },
             readAnswer: @escaping (String) -> String? = { _ in nil }) -> SetupCLI {
    SetupCLI(env: env, paths: paths, steamApp: steamApp, out: out, err: err, readAnswer: readAnswer, macOS: testMacOS)
}

/// The pt-BR strings the app ships, by their English key.
func portugueseStrings() throws -> [String: String] {
    let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Resources/pt-BR.lproj/Localizable.strings")
    return try XCTUnwrap(NSDictionary(contentsOf: file) as? [String: String])
}
