import XCTest
@testable import GluonCore

/// RuntimeSignatureVerifier with an injected runner (which files, which arguments, how failures map) and with the real
/// codesign on a file signed ad hoc.
final class RuntimeSignatureVerifierTests: XCTestCase {
    private let fm = FileManager.default
    private var root = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("gluon-signature-" + UUID().uuidString)
            .resolvingSymlinksInPath()
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() { try? fm.removeItem(at: root) }

    private func touch(_ relative: String, in runtime: URL) throws {
        let file = runtime.appendingPathComponent(relative)
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: file)
    }

    /// A runtime laid out like the published ones: `cx` has an x86_64 loader, `arm64` a `wine.app` bundle.
    private func runtime(arm64: Bool) throws -> URL {
        let dir = root.appendingPathComponent(arm64 ? "arm64" : "cx")
        try touch("bin/wine", in: dir)
        try touch("lib/wine/x86_64-windows/ntdll.dll", in: dir)
        if arm64 {
            try touch("lib/wine/aarch64-unix/wine.app/Contents/MacOS/wine", in: dir)
            try touch("lib/wine/aarch64-unix/ntdll.so", in: dir)
        } else {
            try touch("lib/wine/x86_64-unix/wine", in: dir)
        }
        return dir
    }

    final class Calls: @unchecked Sendable {
        var all: [[String]] = []
    }

    /// A verifier whose runner records each call and answers with `answer`.
    private func verifier(_ calls: Calls, teamID: String? = "ABCDE12345",
                          answer: @escaping @Sendable (String, [String]) throws -> ProcessResult = { _, _ in
                              ProcessResult(status: 0, output: "", timedOut: false)
                          }) -> RuntimeSignatureVerifier {
        var verifier = RuntimeSignatureVerifier(teamID: teamID)
        verifier.run = { tool, arguments in
            calls.all.append([tool] + arguments)
            return try answer(tool, arguments)
        }
        return verifier
    }

    private func codesign(_ file: URL) -> [String] {
        ["/usr/bin/codesign", "--verify", "--strict", "--check-notarization", "-R",
         #"=anchor apple generic and certificate leaf[subject.OU] = "ABCDE12345" and notarized"#, file.path]
    }

    func testEveryLoaderIsCheckedForTheTeamAndNotarization() async throws {
        let cx = try runtime(arm64: false)
        let calls = Calls()
        try await verifier(calls).verify(runtime: cx)
        XCTAssertEqual(calls.all, [codesign(cx.appendingPathComponent("bin/wine")),
                                   codesign(cx.appendingPathComponent("lib/wine/x86_64-unix/wine"))])
    }

    func testABundleIsAlsoAssessedByGatekeeper() async throws {
        let arm64 = try runtime(arm64: true)
        let calls = Calls()
        try await verifier(calls).verify(runtime: arm64)
        let app = arm64.appendingPathComponent("lib/wine/aarch64-unix/wine.app")
        XCTAssertEqual(calls.all, [codesign(arm64.appendingPathComponent("bin/wine")), codesign(app),
                                   ["/usr/sbin/spctl", "--assess", "--type", "execute", app.path]])
    }

    func testAFailedCheckNamesTheFileAndTheToolsWords() async throws {
        let arm64 = try runtime(arm64: true)
        let refusals: [(String, ProcessResult, RuntimeInstallFailure)] = [
            ("codesign", ProcessResult(status: 3, output: "code failed to satisfy specified code requirement(s)\n",
                                       timedOut: false),
             .untrusted("bin/wine: code failed to satisfy specified code requirement(s)")),
            ("spctl", ProcessResult(status: 3, output: "rejected", timedOut: false),
             .untrusted("lib/wine/aarch64-unix/wine.app: rejected")),
            ("codesign", ProcessResult(status: 15, output: "", timedOut: true),
             .untrusted("bin/wine: the check timed out")),
        ]
        for (tool, result, failure) in refusals {
            let calls = Calls()
            let refusing = verifier(calls) { called, _ in
                called.hasSuffix(tool) ? result : ProcessResult(status: 0, output: "", timedOut: false)
            }
            do {
                try await refusing.verify(runtime: arm64)
                XCTFail("accepted a runtime \(tool) refused")
            } catch {
                XCTAssertEqual(error as? RuntimeInstallFailure, failure)
            }
        }
    }

    func testAToolThatDoesNotRunRefusesTheRuntime() async throws {
        let cx = try runtime(arm64: false)
        let broken = verifier(Calls()) { _, _ in throw ProcessError.launchFailed("no such file") }
        do {
            try await broken.verify(runtime: cx)
            XCTFail("accepted a runtime nothing checked")
        } catch {
            guard case .untrusted(let detail)? = error as? RuntimeInstallFailure else { return XCTFail("\(error)") }
            XCTAssertTrue(detail.hasPrefix("bin/wine: codesign did not run"), detail)
        }
    }

    func testARuntimeWithoutItsLoaderIsRefused() async throws {
        let empty = root.appendingPathComponent("empty")
        try fm.createDirectory(at: empty, withIntermediateDirectories: true)
        let calls = Calls()
        do {
            try await verifier(calls).verify(runtime: empty)
            XCTFail("accepted a runtime without Wine")
        } catch {
            XCTAssertEqual(error as? RuntimeInstallFailure, .untrusted("bin/wine is missing"))
        }
        XCTAssertEqual(calls.all, [])
    }

    func testWithoutATeamNothingIsAccepted() async throws {
        let calls = Calls()
        do {
            try await verifier(calls, teamID: nil).verify(runtime: try runtime(arm64: false))
            XCTFail("a copy without a team accepted a runtime")
        } catch {
            XCTAssertEqual(error as? RuntimeInstallFailure, .developmentCopy)
        }
        XCTAssertEqual(calls.all, [])
    }

    func testTheTeamComesFromTheAppsInfoPlist() throws {
        func bundle(_ value: String?) throws -> Bundle {
            let dir = root.appendingPathComponent(UUID().uuidString + ".app")
            try fm.createDirectory(at: dir.appendingPathComponent("Contents"), withIntermediateDirectories: true)
            var info: [String: Any] = ["CFBundleIdentifier": "test." + UUID().uuidString]
            if let value { info[RuntimeSignatureVerifier.teamIDInfoKey] = value }
            let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            try data.write(to: dir.appendingPathComponent("Contents/Info.plist"))
            return try XCTUnwrap(Bundle(url: dir))
        }
        XCTAssertEqual(RuntimeSignatureVerifier.appTeamID(bundle: try bundle("ABCDE12345")), "ABCDE12345")
        XCTAssertNil(RuntimeSignatureVerifier.appTeamID(bundle: try bundle("")), "an ad hoc build writes none")
        XCTAssertNil(RuntimeSignatureVerifier.appTeamID(bundle: try bundle("abcde12345")))
        XCTAssertNil(RuntimeSignatureVerifier.appTeamID(bundle: try bundle("ABCDE1234")))
        XCTAssertNil(RuntimeSignatureVerifier.appTeamID(bundle: try bundle(nil)))
    }

    /// The real codesign: a loader signed ad hoc, as a development build signs it, has no Developer ID of the team.
    func testTheRealCodesignRefusesALoaderSignedAdHoc() async throws {
        let dir = root.appendingPathComponent("adhoc")
        try fm.createDirectory(at: dir.appendingPathComponent("bin"), withIntermediateDirectories: true)
        let loader = dir.appendingPathComponent("bin/wine")
        try fm.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: loader)
        let signed = try await ProcessRunner.run("/usr/bin/codesign", ["--force", "--sign", "-", loader.path])
        XCTAssertTrue(signed.ok, signed.output)
        do {
            try await RuntimeSignatureVerifier(teamID: "ABCDE12345").verify(runtime: dir)
            XCTFail("accepted a loader signed ad hoc")
        } catch {
            guard case .untrusted(let detail)? = error as? RuntimeInstallFailure else { return XCTFail("\(error)") }
            XCTAssertTrue(detail.hasPrefix("bin/wine: "), detail)
        }
    }
}
