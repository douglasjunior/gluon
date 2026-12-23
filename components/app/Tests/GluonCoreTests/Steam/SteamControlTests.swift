import XCTest
@testable import GluonCore

final class SteamControlTests: XCTestCase {
    /// `open` hands its environment to the app it opens, and Steam writes its own into its crash dumps, which it
    /// uploads: what opens Steam gets the user's session and Gluon's variables, never the rest of the caller's.
    func testOpeningSteamPassesOnOnlyTheSessionAndGluonVariables() async throws {
        let opener = FileManager.default.temporaryDirectory.appendingPathComponent("gluon-open-" + UUID().uuidString)
        try "#!/bin/sh\necho \"args=$*\"\n/usr/bin/env\n".write(to: opener, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: opener.path)
        defer { try? FileManager.default.removeItem(at: opener) }
        let variables = ["AWS_SECRET_ACCESS_KEY": "secret",
                         "DYLD_LIBRARY_PATH_GLUON_TEST": "x", "GLUON_ENABLER_DISABLE": "webpatch",
                         "LC_GLUON_TEST": "C"]
        for (key, value) in variables { setenv(key, value, 1) }
        defer { variables.keys.forEach { unsetenv($0) } }

        let result = await SteamControl.open(["-a", "/Applications/Steam.app"], opener: opener.path)
        let lines = try XCTUnwrap(result).output.split(separator: "\n").map(String.init)

        XCTAssertTrue(lines.contains("args=-a /Applications/Steam.app"))
        XCTAssertFalse(lines.contains { $0.hasPrefix("AWS_SECRET_ACCESS_KEY=") })
        XCTAssertFalse(lines.contains { $0.hasPrefix("DYLD_") })
        XCTAssertTrue(lines.contains("GLUON_ENABLER_DISABLE=webpatch"))
        XCTAssertTrue(lines.contains("LC_GLUON_TEST=C"))
        XCTAssertTrue(lines.contains { $0.hasPrefix("HOME=") })
        XCTAssertTrue(lines.contains { $0.hasPrefix("PATH=") })
    }
}
