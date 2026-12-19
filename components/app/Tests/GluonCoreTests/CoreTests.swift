import XCTest
import GluonKit
@testable import GluonCore

final class CoreTests: XCTestCase {
    func tmp() -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("gluon-test-" + UUID().uuidString)
        try! FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    func testStateRoundTrip() throws {
        let home = tmp(); let p = Paths(home: home)
        XCTAssertTrue(SetupState().defaultForWindowsGames, "a first setup uses Gluon for all Windows games")
        var s = SetupState(); s.setupComplete = true; s.steamMode = .installed; s.defaultForWindowsGames = false
        try s.save(p)
        XCTAssertEqual(SetupState.load(p), s)
        XCTAssertEqual(SetupState.load(Paths(home: tmp())), SetupState())
        var a = GluonSettings(); a.msync = false; try a.save(p)
        XCTAssertFalse(GluonSettings.load(p).msync)
    }

    func testSteamLocatorFakePaths() async throws {
        let dir = tmp(); try FileManager.default.createDirectory(at: dir.appendingPathComponent("Steam.app"), withIntermediateDirectories: true)
        let r = await SteamLocator.locate(home: tmp(), applicationDirs: [dir.path], useSpotlight: false)
        XCTAssertEqual(SteamLocator.found(r).map(\.path), [dir.path + "/Steam.app"])
        XCTAssertEqual(r.count, 2)
    }

    func testGptkFindDownloaded() throws {
        let d = tmp()
        for n in ["Game_Porting_Toolkit_3.0.dmg", "Game_Porting_Toolkit_4.0.dmg", "other.dmg", "notes.txt"] { FileManager.default.createFile(atPath: d.appendingPathComponent(n).path, contents: Data()) }
        XCTAssertEqual(GptkImporter.findDownloaded(in: d)?.lastPathComponent, "Game_Porting_Toolkit_4.0.dmg")
        XCTAssertFalse(GptkImporter(paths: Paths(home: d)).isImported(env: [:]))
    }

    func testProcessRunnerStreamingAndTimeout() async throws {
        final class Lines: @unchecked Sendable { var v: [String] = []; let l = NSLock(); func add(_ s: String) { l.lock(); v.append(s); l.unlock() } }
        let lines = Lines()
        let r = try await ProcessRunner.run("/bin/sh", ["-c", "echo a; echo b >&2; printf c"]) { lines.add($0) }
        XCTAssertTrue(r.ok)
        XCTAssertEqual(Set(lines.v), ["a", "b", "c"])
        let t = try await ProcessRunner.run("/bin/sleep", ["5"], timeout: 0.3)
        XCTAssertTrue(t.timedOut)
        let task = Task { try await ProcessRunner.run("/bin/sleep", ["5"]) }
        try await Task.sleep(nanoseconds: 200_000_000); task.cancel()
        let c = try await task.value
        XCTAssertNotEqual(c.status, 0)
    }

    func testSystemCheck() {
        let sc = SystemCheck(paths: Paths(home: tmp()), useSpotlight: false)
        let macOS = sc.macOS(OperatingSystemVersion(majorVersion: 15, minorVersion: 5, patchVersion: 0))
        XCTAssertEqual(macOS.status, .ok)
        XCTAssertEqual(macOS.detail, "macOS 15.5")
        var big = sc; big.requiredBytes = Int64.max
        XCTAssertEqual(big.space().status, .failed)
    }

    func testRosettaIsRequiredOnlyWhenTheCxRuntimeIsUsed() async {
        var sc = SystemCheck(paths: Paths(home: tmp()), useSpotlight: false)
        let required = await sc.rosetta()
        XCTAssertTrue(required.required)
        sc.rosettaRequired = false
        let optional = await sc.rosetta()
        XCTAssertFalse(optional.required)
    }

    func testQuitReturnsImmediatelyWhenNotRunning() async {
        var asked = false
        let ok = await SteamControl.quit(running: { false }, requestQuit: { asked = true }, requestExitURL: { asked = true })
        XCTAssertTrue(ok)
        XCTAssertFalse(asked)
    }

    func testQuitSucceedsAfterQuitEvent() async {
        var alive = true, events = 0
        let ok = await SteamControl.quit(timeout: 5, retryAfter: 2, pollInterval: 0.01,
                                         running: { alive }, requestQuit: { events += 1; alive = false }, requestExitURL: { events += 100 })
        XCTAssertTrue(ok)
        XCTAssertEqual(events, 1)
    }

    func testQuitFallsBackToExitURLThenTimesOut() async {
        var quits = 0, urls = 0
        let ok = await SteamControl.quit(timeout: 0.5, retryAfter: 0.1, pollInterval: 0.01,
                                         running: { true }, requestQuit: { quits += 1 }, requestExitURL: { urls += 1 })
        XCTAssertFalse(ok)
        XCTAssertEqual(quits, 1)
        XCTAssertEqual(urls, 1)
    }

}
