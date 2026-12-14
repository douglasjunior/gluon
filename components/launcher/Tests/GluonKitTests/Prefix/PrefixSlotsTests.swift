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

    func testAPrefixWithoutAMarkerIsCx() throws {
        mkdir(prefix)
        XCTAssertEqual(try PrefixSlots.variant(of: prefix), .cx)
        write(FileSystem.join(prefix, ".gluon-variant"), "arm64\n")
        XCTAssertEqual(try PrefixSlots.variant(of: prefix), .arm64)
        write(FileSystem.join(prefix, ".gluon-variant"), "upstream\n")
        XCTAssertThrowsError(try PrefixSlots.variant(of: prefix))
    }

    func testANewPrefixIsMarkedWithItsVariant() throws {
        XCTAssertNil(try slots().activate(.arm64))
        XCTAssertEqual(marker(prefix), "arm64\n")
        XCTAssertEqual(snapshot(FileSystem.join(tmp, "cd")), ["d pfx", "f pfx/.gluon-variant = arm64\n"])
    }

    func testTheSameVariantChangesNothing() throws {
        write(FileSystem.join(prefix, "drive_c/x"), "x")
        let before = snapshot(tmp)
        XCTAssertNil(try slots().activate(.cx))
        XCTAssertEqual(snapshot(tmp), before, "an unmarked cx prefix is used as it is, without a marker")
        XCTAssertEqual(notices, [])
    }

    func testAnotherVariantParksTheActivePrefixAndStartsANewOne() throws {
        write(FileSystem.join(prefix, "drive_c/cx.txt"), "cx")
        let change = try slots().activate(.arm64)
        XCTAssertEqual(change, PrefixSlots.Switch(from: .cx, parked: prefix + ".cx"))
        XCTAssertEqual(text(prefix + ".cx/drive_c/cx.txt"), "cx")
        XCTAssertEqual(snapshot(prefix), ["f .gluon-variant = arm64\n"])
        XCTAssertEqual(notices.count, 1)
    }

    func testSwitchingBackRestoresTheParkedPrefix() throws {
        write(FileSystem.join(prefix, ".gluon-variant"), "arm64\n")
        write(FileSystem.join(prefix, "drive_c/arm64.txt"), "arm64")
        write(prefix + ".cx/drive_c/cx.txt", "cx")
        let change = try slots().activate(.cx)
        XCTAssertEqual(change, PrefixSlots.Switch(from: .arm64, parked: prefix + ".arm64"))
        XCTAssertEqual(text(FileSystem.join(prefix, "drive_c/cx.txt")), "cx")
        XCTAssertEqual(text(prefix + ".arm64/drive_c/arm64.txt"), "arm64")
        XCTAssertFalse(FileSystem.entryExists(prefix + ".cx"))
        XCTAssertNil(marker(prefix), "the restored cx prefix keeps having no marker")
    }

    func testAMissingActivePrefixBringsBackTheParkedOne() throws {
        write(prefix + ".arm64/.gluon-variant", "arm64\n")
        XCTAssertNil(try slots().activate(.arm64))
        XCTAssertEqual(marker(prefix), "arm64\n")
        XCTAssertFalse(FileSystem.entryExists(prefix + ".arm64"))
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

    func testADryRunReportsTheSwitchAndMovesNothing() throws {
        write(FileSystem.join(prefix, "drive_c/cx.txt"), "cx")
        let ops = testOps(dryRun: true, stderr: { _ in })
        _ = try PrefixSlots(prefix: prefix, ops: ops).activate(.arm64)
        XCTAssertEqual(ops.actions, ["rename \(prefix) \(prefix).cx", "write \(prefix)/.gluon-variant"])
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

    func testTheUsersDataMovesFromTheParkedPrefixAndTheNewerCopyWins() {
        let old = profile(prefix + ".cx", "crossover")
        let new = profile(prefix, "tester")
        let old2020 = Date(timeIntervalSince1970: 1_600_000_000), new2024 = Date(timeIntervalSince1970: 1_700_000_000)
        write(FileSystem.join(old, "Documents/My Games/G/save.dat"), "cx save", mtime: new2024)
        write(FileSystem.join(old, "Saved Games/G/slot"), "slot")
        write(FileSystem.join(old, "AppData/Local/G/config.ini"), "local")
        write(FileSystem.join(old, "AppData/Roaming/G/profile"), "roaming")
        write(FileSystem.join(old, "Desktop/shortcut.lnk"), "stays")
        write(FileSystem.join(new, "Documents/My Games/G/save.dat"), "older", mtime: old2020)
        let change = PrefixSlots.Switch(from: .cx, parked: prefix + ".cx")
        slots().carryProfile(from: change, layout: layout(.arm64))
        XCTAssertEqual(text(FileSystem.join(new, "Documents/My Games/G/save.dat")), "cx save")
        XCTAssertEqual(text(FileSystem.join(new, "Saved Games/G/slot")), "slot")
        XCTAssertEqual(text(FileSystem.join(new, "AppData/Local/G/config.ini")), "local")
        XCTAssertEqual(text(FileSystem.join(new, "AppData/Roaming/G/profile")), "roaming")
        XCTAssertFalse(FileSystem.entryExists(FileSystem.join(new, "Desktop")))
        XCTAssertEqual(text(FileSystem.join(old, "Desktop/shortcut.lnk")), "stays")
        let backups = snapshot(FileSystem.join(prefix, ProfileLayout.backupDirName))
        XCTAssertTrue(backups.contains("f STAMP/cx/Documents/My Games/G/save.dat = older"), "\(backups)")
    }

    func testAFolderThatLeavesTheParkedPrefixIsNotFollowed() {
        let old = profile(prefix + ".cx", "crossover")
        let new = profile(prefix, "tester")
        let home = FileSystem.join(tmp, "home/Documents")
        write(FileSystem.join(home, "private.txt"), "mac")
        link(home, FileSystem.join(old, "Documents"))
        slots().carryProfile(from: PrefixSlots.Switch(from: .cx, parked: prefix + ".cx"), layout: layout(.arm64))
        XCTAssertEqual(text(FileSystem.join(home, "private.txt")), "mac")
        XCTAssertFalse(FileSystem.entryExists(FileSystem.join(new, "Documents/private.txt")))
    }

    func testNothingIsCarriedWithoutAProfileOnBothSides() {
        write(FileSystem.join(prefix + ".cx", "drive_c/users/crossover/Documents/a"), "a")
        mkdir(prefix)
        let ops = testOps(dryRun: true, stderr: { _ in })
        PrefixSlots(prefix: prefix, ops: ops).carryProfile(from: PrefixSlots.Switch(from: .cx, parked: prefix + ".cx"),
                                                            layout: layout(.arm64))
        XCTAssertEqual(ops.actions, [])
    }
}
