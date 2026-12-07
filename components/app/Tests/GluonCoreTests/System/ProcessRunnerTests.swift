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
}
