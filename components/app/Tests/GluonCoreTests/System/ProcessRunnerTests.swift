import XCTest
@testable import GluonCore

final class ProcessRunnerTests: XCTestCase {
    private actor LineCollector {
        var lines: [String] = []
        func append(_ line: String) { lines.append(line) }
        func snapshot() -> [String] { lines }
    }

    func testSurvivesInvalidUTF8BytesInOutputAndStreamedLines() async throws {
        let collector = LineCollector()
        let result = try await ProcessRunner.run(
            "/bin/sh",
            ["-c", "printf 'ok-before\\377\\376ok-after\\ntail\\200end'"],
            onLine: { line in
                Task { await collector.append(line) }
            }
        )
        // Wait briefly for detached line-collector tasks to drain.
        try await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertTrue(result.ok)
        XCTAssertEqual(result.output, "ok-before\u{FFFD}\u{FFFD}ok-after\ntail\u{FFFD}end")
        let streamed = await collector.snapshot()
        XCTAssertEqual(streamed, ["ok-before\u{FFFD}\u{FFFD}ok-after", "tail\u{FFFD}end"])
    }
}
