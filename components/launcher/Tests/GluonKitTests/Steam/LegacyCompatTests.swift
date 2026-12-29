import XCTest
@testable import GluonKit

final class LegacyCompatTests: XCTestCase {
    var tmp = ""
    override func setUp() {
        tmp = makeTemp()
        mkdir(FileSystem.join(tmp, "lib/steamapps/common/Bioshock"))
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    private var appSupport: String { FileSystem.join(tmp, "support") }
    private var library: String { FileSystem.join(tmp, "lib") }
    private var installPath: String { FileSystem.join(library, "steamapps/common/Bioshock") }
    private var fetched: String { FileSystem.join(LegacyCompat.sourceDir(appSupport: appSupport), "Steam.dll") }
    private var placed: String { FileSystem.join(library, "Steam.dll") }

    private func text(_ path: String) -> String? {
        FileSystem.readBytes(path).map { String(decoding: $0, as: UTF8.self) }
    }

    @discardableResult
    private func place(_ ops: Ops? = nil) -> LegacyCompat.Placement {
        LegacyCompat.place(appSupport: appSupport, library: .found(GameLibrary(root: library)),
                           ops: ops ?? testOps(stderr: { _ in }))
    }

    func testPlaceCopiesTheFileToTheLibraryRootAndRecordsIt() {
        write(fetched, "valve")
        place()
        XCTAssertEqual(text(placed), "valve")
        XCTAssertEqual(LegacyCompat.placements(appSupport: appSupport), [placed])
    }

    /// The enabler runs SteamService.exe from Gluon's folder (ADR 0055); it is fetched but never copied anywhere.
    func testSteamServiceIsFetchedFromValvesLegacycompatAndNeverPlaced() {
        let service = LegacyCompat.files.first { $0.name == "SteamService.exe" }
        XCTAssertEqual(service?.packageMember, "legacycompat/SteamService.exe")
        XCTAssertEqual(service?.home, .appSupport)
        write(fetched, "valve")
        write(FileSystem.join(LegacyCompat.sourceDir(appSupport: appSupport), "SteamService.exe"), "service")
        place()
        XCTAssertFalse(FileSystem.entryExists(FileSystem.join(library, "SteamService.exe")))
        XCTAssertEqual(LegacyCompat.placements(appSupport: appSupport), [placed])
    }

    func testPlaceDoesNothingBeforeTheFetchOrOutsideALibrary() {
        mkdir(library)
        place()
        XCTAssertFalse(FileSystem.entryExists(placed))
        write(fetched, "valve")
        for outside in [GameLibrary.Lookup.noGame, .noLibrary] {
            XCTAssertEqual(LegacyCompat.place(appSupport: appSupport, library: outside, ops: testOps(stderr: { _ in })),
                           .complete)
        }
        XCTAssertEqual(LegacyCompat.placements(appSupport: appSupport), [])
    }

    func testPlaceUpdatesItsOwnFileAndLeavesAnUpToDateOneAlone() {
        write(fetched, "v1")
        place()
        write(fetched, "v2")
        place()
        XCTAssertEqual(text(placed), "v2")
        let again = testOps(dryRun: true, stderr: { _ in })
        place(again)
        XCTAssertEqual(again.actions, [])
        XCTAssertEqual(LegacyCompat.placements(appSupport: appSupport), [placed])
    }

    func testPlaceNeverOverwritesOrClaimsAFileItDidNotWrite() {
        write(fetched, "valve")
        write(placed, "someone else's")
        place()
        XCTAssertEqual(text(placed), "someone else's")
        XCTAssertEqual(LegacyCompat.placements(appSupport: appSupport), [])
        write(placed, "valve")  // identical content that Gluon did not write is not Gluon's to remove either
        place()
        XCTAssertEqual(LegacyCompat.placements(appSupport: appSupport), [])
    }

    func testDryRunReportsTheCopyAndTheRecordAndWritesNothing() {
        write(fetched, "valve")
        mkdir(library)
        let ops = testOps(dryRun: true, stderr: { _ in })
        place(ops)
        XCTAssertEqual(ops.actions.first, "copy \(fetched) \(placed)")
        XCTAssertEqual(ops.actions.count, 2)
        XCTAssertFalse(FileSystem.entryExists(placed))
        XCTAssertEqual(LegacyCompat.placements(appSupport: appSupport), [])
    }

    func testRemoveDeletesExactlyWhatWasPlaced() {
        write(fetched, "valve")
        place()
        let other = FileSystem.join(tmp, "lib2/Steam.dll")
        write(other, "not ours")
        XCTAssertEqual(LegacyCompat.removePlacements(appSupport: appSupport).removed, [placed])
        XCTAssertFalse(FileSystem.entryExists(placed))
        XCTAssertEqual(text(other), "not ours")
        XCTAssertFalse(FileSystem.entryExists(LegacyCompat.placementsFile(appSupport: appSupport)))
        XCTAssertEqual(LegacyCompat.removePlacements(appSupport: appSupport), LegacyCompat.Removal())
    }

    func testRemoveLeavesAFileTheUserReplacedAndForgetsIt() {
        write(fetched, "valve")
        place()
        write(placed, "the user's own Steam.dll")
        let removal = LegacyCompat.removePlacements(appSupport: appSupport)
        XCTAssertEqual(removal, LegacyCompat.Removal(removed: [], changed: [placed], failed: []))
        XCTAssertEqual(text(placed), "the user's own Steam.dll")
        XCTAssertFalse(FileSystem.entryExists(LegacyCompat.placementsFile(appSupport: appSupport)))
    }

    func testRemoveKeepsAFileItCouldNotDeleteInTheRecordAndReportsIt() throws {
        write(fetched, "valve")
        place()
        chmod(library, 0o555)  // the folder is read-only: the file cannot be unlinked
        defer { chmod(library, 0o755) }
        let removal = LegacyCompat.removePlacements(appSupport: appSupport)
        XCTAssertEqual(removal, LegacyCompat.Removal(removed: [], changed: [], failed: [placed]))
        XCTAssertTrue(FileSystem.isFile(placed))
        XCTAssertEqual(LegacyCompat.placements(appSupport: appSupport), [placed])
        chmod(library, 0o755)
        XCTAssertEqual(LegacyCompat.removePlacements(appSupport: appSupport).removed, [placed])
    }

    func testAnUpdatedValveFileReplacesOnlyAnUnchangedPlacement() {
        write(fetched, "v1")
        place()
        write(placed, "edited by the user")
        write(fetched, "v2")
        place()
        XCTAssertEqual(text(placed), "edited by the user")
    }

    // MARK: Failure

    func testPlaceReportsAnUnwritableLibraryRootAndDoesNotThrow() {
        write(fetched, "valve")
        chmod(library, 0o555)
        defer { chmod(library, 0o755) }
        var notices: [String] = []
        XCTAssertEqual(place(testOps(stderr: { notices.append($0) })), .failed)
        XCTAssertEqual(notices.count, 1)
        XCTAssertTrue(notices[0].hasPrefix("gluon: could not place Steam.dll in \(library)"))
        XCTAssertEqual(LegacyCompat.placements(appSupport: appSupport), [])
    }

    func testALibraryThatFailsTheChecksIsAFailedPlacement() {
        var notices: [String] = []
        let ops = testOps(stderr: { notices.append($0) })
        XCTAssertEqual(LegacyCompat.place(appSupport: appSupport, library: .unusable(root: library), ops: ops), .complete)
        write(fetched, "valve")
        XCTAssertEqual(LegacyCompat.place(appSupport: appSupport, library: .unusable(root: library), ops: ops), .failed)
        XCTAssertEqual(notices.count, 1)
        XCTAssertTrue(notices[0].hasPrefix("gluon: could not place Steam.dll in \(library)"))
        XCTAssertFalse(FileSystem.entryExists(placed))
        XCTAssertEqual(LegacyCompat.placements(appSupport: appSupport), [])
    }

    func testPrefixPreparationGoesOnWhenThePlacementFails() throws {
        write(fetched, "valve")
        let context = makeContext(tmp, ["GLUON_APP_SUPPORT": appSupport, "SteamAppId": "5",
                                        "STEAM_COMPAT_INSTALL_PATH": installPath])
        let prefix = FileSystem.join(tmp, "pfx")
        write(FileSystem.join(prefix, PrefixSlots.bootMarkerName))
        chmod(library, 0o555)
        defer { chmod(library, 0o755) }
        let ops = testOps(stderr: { _ in }, runner: { _, _, _ in 0 })
        let outcome = try PrefixSetup.prepare(
            PrefixSetup.Request(ctx: context, env: context.env, wine: ["/nonexistent-wine"], prefix: prefix,
                                backends: Backends(d3d9: .wined3d, d3d11: .wined3d, d3d12: .wined3d),
                                switchesPrefix: true),
            ops: ops)
        XCTAssertTrue(outcome.legacyCompatFailed)
    }

    func testThePlacementInTheLibraryLeavesTheSteamclientDllsToThePrefix() {
        write(FileSystem.join(LegacyCompat.sourceDir(appSupport: appSupport), "steamclient.dll"), "valve")
        place()
        XCTAssertEqual(LegacyCompat.placements(appSupport: appSupport), [])
        XCTAssertFalse(FileSystem.entryExists(FileSystem.join(library, "steamclient.dll")))
    }

    func testTheLauncherPlacesTheFileWhenItPreparesAPrefix() {
        write(fetched, "valve")
        mkdir(library)
        let context = makeContext(tmp, ["GLUON_APP_SUPPORT": appSupport, "SteamAppId": "5",
                                        "STEAM_COMPAT_DATA_PATH": FileSystem.join(tmp, "cd"),
                                        "STEAM_COMPAT_INSTALL_PATH": installPath])
        let ops = testOps(dryRun: true, stderr: { _ in })
        XCTAssertEqual(Launcher.main(argv: ["gluon", "run", "/nonexistent.exe"], ctx: context, ops: ops), 0)
        XCTAssertTrue(ops.actions.contains("copy \(fetched) \(placed)"))
    }
}
