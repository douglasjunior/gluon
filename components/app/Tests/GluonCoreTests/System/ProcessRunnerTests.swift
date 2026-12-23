import XCTest
@testable import GluonCore

final class ProcessRunnerTests: XCTestCase {
    private final class LockedLines: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [String] = []

        func append(_ line: String) {
            lock.lock()
            lines.append(line)
            lock.unlock()
        }

        func snapshot() -> [String] {
            lock.lock()
            defer { lock.unlock() }
            return lines
        }
    }

    func testSurvivesInvalidUTF8BytesInOutputAndStreamedLines() async throws {
        let collector = LockedLines()
        let result = try await ProcessRunner.run(
            "/bin/sh",
            ["-c", "printf 'ok-before\\377\\376ok-after\\ntail\\200end'"],
            onLine: { line in
                collector.append(line)
            }
        )

        XCTAssertTrue(result.ok)
        XCTAssertEqual(result.output, "ok-before\u{FFFD}\u{FFFD}ok-after\ntail\u{FFFD}end")
        XCTAssertEqual(collector.snapshot(), ["ok-before\u{FFFD}\u{FFFD}ok-after", "tail\u{FFFD}end"])
    }

    func testInheritFiltersTheEnvironmentWithOrWithoutExtraVariables() async throws {
        setenv("GLUON_TEST_INHERITED", "1", 1)
        defer { unsetenv("GLUON_TEST_INHERITED") }
        for env in [nil, ["GLUON_TEST_EXTRA": "1"]] {
            let result = try await ProcessRunner.run("/usr/bin/env", env: env,
                                                     inherit: { !$0.hasPrefix("GLUON_TEST_") })
            XCTAssertFalse(result.output.contains("GLUON_TEST_INHERITED"), "env: \(String(describing: env))")
            XCTAssertEqual(result.output.contains("GLUON_TEST_EXTRA=1"), env != nil)
        }
    }
}
