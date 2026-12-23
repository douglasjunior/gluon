import XCTest
@testable import GluonCore

final class SteamControlTests: XCTestCase {
    /// `open` hands its environment to the app it opens, and Steam writes its own into its crash dumps, which it
    /// uploads: what opens Steam gets the user's session and the variables Gluon reads there, never the rest of the
    /// caller's, the `GLUON_` secrets of the release tooling included.
    func testOpeningSteamPassesOnOnlyTheSessionAndGluonVariables() async throws {
        let opener = FileManager.default.temporaryDirectory.appendingPathComponent("gluon-open-" + UUID().uuidString)
        try "#!/bin/sh\necho \"args=$*\"\n/usr/bin/env\n".write(to: opener, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: opener.path)
        defer { try? FileManager.default.removeItem(at: opener) }
        let variables = ["AWS_SECRET_ACCESS_KEY": "secret", "GLUON_CATALOG_SIGNING_KEY": "seed",
                         "DYLD_LIBRARY_PATH_GLUON_TEST": "x", "GLUON_ENABLER_DISABLE": "webpatch",
                         "LC_GLUON_TEST": "C"]
        for (key, value) in variables { setenv(key, value, 1) }
        defer { variables.keys.forEach { unsetenv($0) } }

        let result = await SteamControl.open(["-a", "/Applications/Steam.app"], opener: opener.path)
        let lines = try XCTUnwrap(result).output.split(separator: "\n").map(String.init)

        XCTAssertTrue(lines.contains("args=-a /Applications/Steam.app"))
        XCTAssertFalse(lines.contains { $0.hasPrefix("AWS_SECRET_ACCESS_KEY=") })
        XCTAssertFalse(lines.contains { $0.hasPrefix("GLUON_CATALOG_SIGNING_KEY=") })
        XCTAssertFalse(lines.contains { $0.hasPrefix("DYLD_") })
        XCTAssertTrue(lines.contains("GLUON_ENABLER_DISABLE=webpatch"))
        XCTAssertTrue(lines.contains("LC_GLUON_TEST=C"))
        XCTAssertTrue(lines.contains { $0.hasPrefix("HOME=") })
        XCTAssertTrue(lines.contains { $0.hasPrefix("PATH=") })
    }

    /// The list is what the launcher's `EnvKey` and the enabler's sources name: a variable added to either has to
    /// reach Steam, and nothing else of Gluon's does.
    func testSteamGetsExactlyTheGluonVariablesTheLauncherAndTheEnablerName() throws {
        var components = URL(fileURLWithPath: #filePath)
        while components.lastPathComponent != "components" { components.deleteLastPathComponent() }
        var sources = [components.appendingPathComponent("launcher/Sources/GluonKit/Support/EnvKey.swift")]
        let enabler = components.appendingPathComponent("enabler")
        let files = try XCTUnwrap(FileManager.default.enumerator(atPath: enabler.path))
        for case let path as String in files
        where (path.hasSuffix(".c") || path.hasSuffix(".h")) && !path.hasPrefix("tests/") {
            sources.append(enabler.appendingPathComponent(path))
        }
        let literal = try NSRegularExpression(pattern: "\"(GLUON_[A-Z0-9_]+)\"")
        var named = Set<String>()
        for source in sources {
            let text = try String(contentsOf: source, encoding: .utf8)
            for match in literal.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                named.insert(String(text[try XCTUnwrap(Range(match.range(at: 1), in: text))]))
            }
        }
        XCTAssertEqual(AppEnvKey.readInSteam.sorted(), named.sorted())
    }
}
