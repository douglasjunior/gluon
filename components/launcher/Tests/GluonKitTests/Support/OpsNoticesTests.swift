import XCTest
@testable import GluonKit

final class OpsNoticesTests: XCTestCase {
    var tmp = ""
    override func setUp() { tmp = makeTemp() }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    private func openLog() -> (FileHandle, String) {
        let path = FileSystem.join(tmp, "last-run.log")
        FileManager.default.createFile(atPath: path, contents: nil)
        return (FileHandle(forWritingAtPath: path)!, path)
    }

    private func contents(_ path: String) -> String { String(decoding: FileSystem.readBytes(path) ?? [], as: UTF8.self) }

    func testWithoutALogNoticesAndFatalErrorsGoToStderr() {
        var console: [String] = []
        let ops = testOps(stderr: { console.append($0) })
        ops.notice("a\n")
        ops.fatal("b\n")
        XCTAssertEqual(console, ["a\n", "b\n"])
    }

    func testALoggedOpsKeepsNoticesInTheLogAndOnlyFatalErrorsReachStderr() {
        var console: [String] = []
        let (log, path) = openLog()
        let ops = testOps(stderr: { console.append($0) }).logging(to: log)
        ops.notice("a\n")
        ops.fatal("b\n")
        XCTAssertEqual(contents(path), "a\nb\n")
        XCTAssertEqual(console, ["b\n"])
    }

    func testTheSinkIsFixedWhenTheOpsIsMadeSoEarlyCapturesStayInTheLog() {
        var console: [String] = []
        let (log, path) = openLog()
        let ops = testOps(stderr: { console.append($0) }).logging(to: log)
        let captured = ops.notice  // what a caller that keeps the function around would hold
        captured("early\n")
        ops.notice("late\n")
        XCTAssertEqual(contents(path), "early\nlate\n")
        XCTAssertEqual(console, [])
    }

    func testANoticeToAClosedLogDoesNotRaise() throws {
        let (log, _) = openLog()
        let ops = testOps(stderr: { _ in }).logging(to: log)
        try log.close()
        ops.notice("lost\n")  // would raise an Objective-C exception with FileHandle.write
    }
}
