import XCTest
@testable import GluonKit

final class PrefixSlotsTests: XCTestCase {
    var tmp = ""
    var notices: [String] = []
    override func setUp() { tmp = makeTemp(); notices = [] }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    private var prefix: String { FileSystem.join(tmp, "cd/pfx") }
    private func slots(dryRun: Bool = false) -> PrefixSlots {
        PrefixSlots(prefix: prefix, ops: testOps(dryRun: dryRun, stderr: { self.notices.append($0) }))
    }
    private func text(_ path: String) -> String? { FileSystem.readBytes(path).map { String(decoding: $0, as: UTF8.self) } }
    private func marker(_ dir: String) -> String? { text(FileSystem.join(dir, PrefixSlots.markerName)) }

    func testTheLayoutOfACompatDataFolder() {
        XCTAssertEqual(PrefixSlots.activePrefix(in: "/c/7"), "/c/7/pfx")
        XCTAssertEqual(PrefixSlots.driveC(of: "/c/7/pfx"), "/c/7/pfx/drive_c")
        XCTAssertEqual(PrefixSlots.paths(in: "/c/7"), ["/c/7/pfx.arm64", "/c/7/pfx.cx", "/c/7/pfx.new", "/c/7/pfx"])
    }

    func testAPrefixWithoutAMarkerIsCx() throws {
        mkdir(prefix)
        XCTAssertEqual(try PrefixSlots.variant(of: prefix), .cx)
        write(FileSystem.join(prefix, ".gluon-variant"), "arm64\n")
        XCTAssertEqual(try PrefixSlots.variant(of: prefix), .arm64)
        write(FileSystem.join(prefix, ".gluon-variant"), "upstream\n")
        XCTAssertThrowsError(try PrefixSlots.variant(of: prefix))
    }

    private func carryMarker(_ dir: String) -> String? { text(FileSystem.join(dir, PrefixSlots.carryMarkerName)) }

    func testANewPrefixIsMarkedWithItsVariantBeforeItTakesItsName() throws {
        let ops = testOps(dryRun: true, stderr: { _ in })
        try PrefixSlots(prefix: prefix, ops: ops).activate(.arm64)
        XCTAssertEqual(ops.actions, ["mkdir -p \(prefix).new", "write \(prefix).new/.gluon-variant",
                                     "rename \(prefix).new \(prefix)"])
        try slots().activate(.arm64)
        XCTAssertEqual(snapshot(FileSystem.join(tmp, "cd")), ["d pfx", "f pfx/.gluon-variant = arm64\n"])
        try FileManager.default.removeItem(atPath: prefix)
        try slots().activate(.cx)
        XCTAssertEqual(marker(prefix), "cx\n", "every new prefix is marked, cx's too")
    }

    func testAMarkerThatCannotBeWrittenLeavesNoActivePrefix() {
        mkdir(FileSystem.join(prefix + ".new", PrefixSlots.markerName))
        XCTAssertThrowsError(try slots().activate(.arm64))
        XCTAssertFalse(FileSystem.entryExists(prefix), "an unmarked prefix would read as cx")
    }

    func testAPrefixStagedByAnInterruptedLaunchIsMarkedAgainAndFinished() throws {
        write(FileSystem.join(prefix + ".new", PrefixSlots.markerName), "cx\n")
        try slots().activate(.arm64)
        XCTAssertEqual(snapshot(FileSystem.join(tmp, "cd")), ["d pfx", "f pfx/.gluon-variant = arm64\n"])
    }

    func testTheSameVariantChangesNothing() throws {
        write(FileSystem.join(prefix, "drive_c/x"), "x")
        let before = snapshot(tmp)
        try slots().activate(.cx)
        XCTAssertEqual(snapshot(tmp), before, "an unmarked cx prefix is used as it is, without a marker")
        XCTAssertEqual(notices, [])
    }

    func testAnotherVariantParksTheActivePrefixAndStartsANewOneThatCarriesFromIt() throws {
        write(FileSystem.join(prefix, "drive_c/cx.txt"), "cx")
        try slots().activate(.arm64)
        XCTAssertEqual(text(prefix + ".cx/drive_c/cx.txt"), "cx")
        XCTAssertEqual(snapshot(prefix), ["f .gluon-carry-from = cx\n", "f .gluon-variant = arm64\n"])
        XCTAssertFalse(FileSystem.entryExists(prefix + ".new"))
        XCTAssertEqual(notices.count, 1)
    }

    func testSwitchingBackRestoresTheParkedPrefixMarkedToCarry() throws {
        write(FileSystem.join(prefix, ".gluon-variant"), "arm64\n")
        write(FileSystem.join(prefix, "drive_c/arm64.txt"), "arm64")
        write(prefix + ".cx/drive_c/cx.txt", "cx")
        try slots().activate(.cx)
        XCTAssertEqual(text(FileSystem.join(prefix, "drive_c/cx.txt")), "cx")
        XCTAssertEqual(text(prefix + ".arm64/drive_c/arm64.txt"), "arm64")
        XCTAssertFalse(FileSystem.entryExists(prefix + ".cx"))
        XCTAssertNil(marker(prefix), "the restored cx prefix keeps having no marker")
        XCTAssertEqual(carryMarker(prefix), "arm64\n")
    }

    func testAMissingActivePrefixBringsBackTheParkedOne() throws {
        write(prefix + ".arm64/.gluon-variant", "arm64\n")
        try slots().activate(.arm64)
        XCTAssertEqual(marker(prefix), "arm64\n")
        XCTAssertNil(carryMarker(prefix))
        XCTAssertFalse(FileSystem.entryExists(prefix + ".arm64"))
    }

    func testASwitchInterruptedAfterParkingIsFinishedByTheNextLaunch() throws {
        write(prefix + ".cx/drive_c/cx.txt", "cx")
        write(FileSystem.join(prefix + ".new", PrefixSlots.markerName), "arm64\n")
        write(FileSystem.join(prefix + ".new", PrefixSlots.carryMarkerName), "cx\n")
        try slots().activate(.arm64)
        XCTAssertEqual(carryMarker(prefix), "cx\n")
        XCTAssertEqual(marker(prefix), "arm64\n")
    }

    func testAnOccupiedParkingNameStopsBeforeAnythingMoves() {
        write(FileSystem.join(prefix, "drive_c/cx.txt"), "cx")
        mkdir(prefix + ".cx")
        let before = snapshot(tmp)
        XCTAssertThrowsError(try slots().activate(.arm64)) { error in
            XCTAssertEqual(error as? PrefixSlots.Failure, .slotTaken(prefix + ".cx"))
        }
        XCTAssertEqual(snapshot(tmp), before)
    }

    func testATrailingSlashNamesTheSameSlots() {
        XCTAssertEqual(PrefixSlots(prefix: prefix + "/", ops: testOps(stderr: { _ in })).parked(.arm64), prefix + ".arm64")
    }

    func testRequiringAnActivePrefixChecksTheDriveAndVariant() throws {
        XCTAssertThrowsError(try slots().requireActive(.cx)) {
            XCTAssertEqual($0 as? PrefixSlots.Failure, .notActive(.cx))
        }
        mkdir(FileSystem.join(prefix, "drive_c"))
        XCTAssertNoThrow(try slots().requireActive(.cx))
        XCTAssertThrowsError(try slots().requireActive(.arm64))
    }

    func testADryRunReportsTheSwitchAndMovesNothing() throws {
        write(FileSystem.join(prefix, "drive_c/cx.txt"), "cx")
        let ops = testOps(dryRun: true, stderr: { _ in })
        try PrefixSlots(prefix: prefix, ops: ops).activate(.arm64)
        XCTAssertEqual(ops.actions, ["mkdir -p \(prefix).new", "write \(prefix).new/.gluon-variant",
                                     "write \(prefix).new/.gluon-carry-from", "rename \(prefix) \(prefix).cx",
                                     "rename \(prefix).new \(prefix)"])
        XCTAssertFalse(FileSystem.entryExists(prefix + ".cx"))
    }

    // MARK: Profile data

    private func profile(_ dir: String, _ name: String) -> String {
        let users = FileSystem.join(dir, "drive_c/users")
        mkdir(FileSystem.join(users, name))
        link(name, FileSystem.join(users, "steamuser"))
        return FileSystem.join(users, "steamuser")
    }

    private func layout(_ variant: WineVariant) -> ProfileLayout {
        ProfileLayout(variant: variant, login: "tester", ops: testOps(stderr: { _ in }))
    }

    private func markToCarry(from variant: WineVariant) {
        write(FileSystem.join(prefix, PrefixSlots.carryMarkerName), variant.rawValue + "\n")
    }

    func testTheUsersDataMovesFromTheParkedPrefixAndTheNewerCopyWins() {
        let old = profile(prefix + ".cx", "crossover")
        let new = profile(prefix, "tester")
        markToCarry(from: .cx)
        let old2020 = Date(timeIntervalSince1970: 1_600_000_000), new2024 = Date(timeIntervalSince1970: 1_700_000_000)
        write(FileSystem.join(old, "Documents/My Games/G/save.dat"), "cx save", mtime: new2024)
        write(FileSystem.join(old, "Saved Games/G/slot"), "slot")
        write(FileSystem.join(old, "AppData/Local/G/config.ini"), "local")
        write(FileSystem.join(old, "AppData/Roaming/G/profile"), "roaming")
        write(FileSystem.join(old, "Desktop/shortcut.lnk"), "stays")
        write(FileSystem.join(new, "Documents/My Games/G/save.dat"), "older", mtime: old2020)
        slots().carryPending(layout: layout(.arm64))
        XCTAssertEqual(text(FileSystem.join(new, "Documents/My Games/G/save.dat")), "cx save")
        XCTAssertEqual(text(FileSystem.join(new, "Saved Games/G/slot")), "slot")
        XCTAssertEqual(text(FileSystem.join(new, "AppData/Local/G/config.ini")), "local")
        XCTAssertEqual(text(FileSystem.join(new, "AppData/Roaming/G/profile")), "roaming")
        XCTAssertFalse(FileSystem.entryExists(FileSystem.join(new, "Desktop")))
        XCTAssertEqual(text(FileSystem.join(old, "Desktop/shortcut.lnk")), "stays")
        let backups = snapshot(FileSystem.join(prefix, ProfileLayout.backupDirName))
        XCTAssertTrue(backups.contains("f STAMP/cx/Documents/My Games/G/save.dat = older"), "\(backups)")
        XCTAssertNil(carryMarker(prefix), "a finished carry is not repeated")
    }

    func testNothingIsCarriedWithoutTheMarker() {
        let old = profile(prefix + ".cx", "crossover")
        let new = profile(prefix, "tester")
        write(FileSystem.join(old, "Documents/save.dat"), "cx save")
        slots().carryPending(layout: layout(.arm64))
        XCTAssertFalse(FileSystem.entryExists(FileSystem.join(new, "Documents/save.dat")))
    }

    func testASwitchWhoseLaunchStoppedBeforeTheCarryIsCarriedByTheNextLaunch() throws {
        let old = profile(prefix, "crossover")
        write(FileSystem.join(old, "Documents/save.dat"), "cx save")
        try slots().activate(.arm64)
        // The first launch on arm64 ends before the carry; the next one finds the prefix active and the marker there.
        let new = profile(prefix, "tester")
        try slots().activate(.arm64)
        slots().carryPending(layout: layout(.arm64))
        XCTAssertEqual(text(FileSystem.join(new, "Documents/save.dat")), "cx save")
        XCTAssertNil(carryMarker(prefix))
    }

    func testAFolderThatLeavesTheParkedPrefixIsNotFollowed() {
        let old = profile(prefix + ".cx", "crossover")
        let new = profile(prefix, "tester")
        markToCarry(from: .cx)
        let home = FileSystem.join(tmp, "home/Documents")
        write(FileSystem.join(home, "private.txt"), "mac")
        link(home, FileSystem.join(old, "Documents"))
        slots().carryPending(layout: layout(.arm64))
        XCTAssertEqual(text(FileSystem.join(home, "private.txt")), "mac")
        XCTAssertFalse(FileSystem.entryExists(FileSystem.join(new, "Documents/private.txt")))
    }

    func testAParkedPrefixWithoutAProfileIsReportedAndEndsTheCarry() {
        mkdir(prefix + ".cx")
        _ = profile(prefix, "tester")
        markToCarry(from: .cx)
        slots().carryPending(layout: layout(.arm64))
        XCTAssertEqual(notices, ["gluon: \(prefix).cx has no Windows profile, so no saves were moved from it\n"])
        XCTAssertNil(carryMarker(prefix))
    }

    func testAnActivePrefixWithoutAProfileKeepsTheCarryForTheNextLaunch() {
        write(FileSystem.join(profile(prefix + ".cx", "crossover"), "Documents/a"), "a")
        markToCarry(from: .cx)
        slots().carryPending(layout: layout(.arm64))
        XCTAssertEqual(notices.count, 1)
        XCTAssertEqual(carryMarker(prefix), "cx\n")
    }

    func testAFolderThatCannotBeMovedKeepsTheCarryForTheNextLaunch() {
        write(FileSystem.join(profile(prefix + ".cx", "crossover"), "Documents/a"), "a")
        write(FileSystem.join(profile(prefix, "tester"), "Documents"), "a file where the folder belongs")
        markToCarry(from: .cx)
        slots().carryPending(layout: layout(.arm64))
        XCTAssertEqual(notices.count, 1)
        XCTAssertTrue(notices[0].hasPrefix("gluon: could not move Documents from"), notices[0])
        XCTAssertEqual(carryMarker(prefix), "cx\n")
    }

    func testACarryMarkerThatNamesNoVariantIsReportedAndDropped() {
        _ = profile(prefix, "tester")
        write(FileSystem.join(prefix, PrefixSlots.carryMarkerName), "upstream\n")
        slots().carryPending(layout: layout(.arm64))
        XCTAssertEqual(notices.count, 1)
        XCTAssertNil(carryMarker(prefix))
    }
}
