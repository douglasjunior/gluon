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

    private func place(_ ops: Ops? = nil) throws {
        try LegacyCompat.place(appSupport: appSupport, installPath: installPath,
                               ops: ops ?? Ops(stderr: { _ in }))
    }

    func testTheLibraryRootIsTheFolderThatHoldsSteamapps() {
        XCTAssertEqual(LegacyCompat.libraryRoot(installPath: "/a/Steam/steamapps/common/Bioshock"), "/a/Steam")
        XCTAssertEqual(LegacyCompat.libraryRoot(installPath: "/Volumes/G/Lib/steamapps/common/X/Y"), "/Volumes/G/Lib")
        XCTAssertEqual(LegacyCompat.libraryRoot(installPath: "/steamapps/common/X"), "/")
        XCTAssertNil(LegacyCompat.libraryRoot(installPath: "/a/games/Bioshock"))
        XCTAssertNil(LegacyCompat.libraryRoot(installPath: "/a/steamapps/downloading/X"))
        XCTAssertNil(LegacyCompat.libraryRoot(installPath: ""))
    }

    func testPlaceCopiesTheFileToTheLibraryRootAndRecordsIt() throws {
        write(fetched, "valve")
        try place()
        XCTAssertEqual(text(placed), "valve")
        XCTAssertEqual(LegacyCompat.placements(appSupport: appSupport), [placed])
    }

    func testPlaceDoesNothingBeforeTheFetchOrOutsideALibrary() throws {
        mkdir(library)
        try place()
        XCTAssertFalse(FileSystem.entryExists(placed))
        write(fetched, "valve")
        try LegacyCompat.place(appSupport: appSupport, installPath: "/nonexistent/games/X", ops: Ops(stderr: { _ in }))
        XCTAssertEqual(LegacyCompat.placements(appSupport: appSupport), [])
    }

    func testPlaceUpdatesItsOwnFileAndLeavesAnUpToDateOneAlone() throws {
        write(fetched, "v1")
        try place()
        write(fetched, "v2")
        try place()
        XCTAssertEqual(text(placed), "v2")
        let again = Ops(dryRun: true, stderr: { _ in })
        try place(again)
        XCTAssertEqual(again.actions, [])
        XCTAssertEqual(LegacyCompat.placements(appSupport: appSupport), [placed])
    }

    func testPlaceNeverOverwritesOrClaimsAFileItDidNotWrite() throws {
        write(fetched, "valve")
        write(placed, "someone else's")
        try place()
        XCTAssertEqual(text(placed), "someone else's")
        XCTAssertEqual(LegacyCompat.placements(appSupport: appSupport), [])
        write(placed, "valve")  // identical content that Gluon did not write is not Gluon's to remove either
        try place()
        XCTAssertEqual(LegacyCompat.placements(appSupport: appSupport), [])
    }

    func testDryRunReportsTheCopyAndTheRecordAndWritesNothing() throws {
        write(fetched, "valve")
        mkdir(library)
        let ops = Ops(dryRun: true, stderr: { _ in })
        try place(ops)
        XCTAssertEqual(ops.actions.first, "copy \(fetched) \(placed)")
        XCTAssertEqual(ops.actions.count, 2)
        XCTAssertFalse(FileSystem.entryExists(placed))
        XCTAssertEqual(LegacyCompat.placements(appSupport: appSupport), [])
    }

    func testRemoveDeletesExactlyWhatWasPlaced() throws {
        write(fetched, "valve")
        try place()
        let other = FileSystem.join(tmp, "lib2/Steam.dll")
        write(other, "not ours")
        XCTAssertEqual(LegacyCompat.removePlacements(appSupport: appSupport), [placed])
        XCTAssertFalse(FileSystem.entryExists(placed))
        XCTAssertEqual(text(other), "not ours")
        XCTAssertEqual(LegacyCompat.placements(appSupport: appSupport), [])
        XCTAssertEqual(LegacyCompat.removePlacements(appSupport: appSupport), [])
    }

    // MARK: Valve's steamclient DLLs in the prefix

    private var prefix: String { FileSystem.join(tmp, "pfx") }
    private var prefixSteam: String { FileSystem.join(prefix, "drive_c/Program Files (x86)/Steam") }

    private func fetchClients(_ text: String = "valve") {
        for name in ["steamclient.dll", "steamclient64.dll"] {
            write(FileSystem.join(LegacyCompat.sourceDir(appSupport: appSupport), name), text + name)
        }
    }

    private func placeInPrefix(_ ops: Ops? = nil) throws {
        try LegacyCompat.placeInPrefix(appSupport: appSupport, prefix: prefix, ops: ops ?? Ops(stderr: { _ in }))
    }

    func testTheListHoldsSteamDllForTheLibraryAndTheSteamclientDllsForThePrefix() {
        XCTAssertEqual(LegacyCompat.files.filter { $0.home == .steamLibrary }.map(\.name), ["Steam.dll"])
        XCTAssertEqual(LegacyCompat.files.filter { $0.home == .prefixSteamFolder }.map(\.name),
                       ["steamclient.dll", "steamclient64.dll"])
        XCTAssertEqual(LegacyCompat.files.map(\.packageMember),
                       ["legacycompat/Steam.dll", "steamclient.dll", "steamclient64.dll"])
    }

    func testThePrefixGetsValvesSteamclientDllsWhereTheRegistryPointsAndNothingIsRecorded() throws {
        fetchClients()
        try placeInPrefix()
        XCTAssertEqual(text(FileSystem.join(prefixSteam, "steamclient.dll")), "valvesteamclient.dll")
        XCTAssertEqual(text(FileSystem.join(prefixSteam, "steamclient64.dll")), "valvesteamclient64.dll")
        XCTAssertFalse(FileSystem.entryExists(FileSystem.join(prefixSteam, "Steam.dll")))
        XCTAssertEqual(LegacyCompat.placements(appSupport: appSupport), [])
    }

    func testThePrefixIsLeftAloneBeforeTheFetch() throws {
        try placeInPrefix()
        XCTAssertFalse(FileSystem.entryExists(prefixSteam))
    }

    func testThePrefixCopyIsKeptWhileCurrentAndReplacedWhenTheFetchedFileChanges() throws {
        fetchClients("v1")
        try placeInPrefix()
        let again = Ops(dryRun: true, stderr: { _ in })
        try placeInPrefix(again)
        XCTAssertEqual(again.actions, [])
        fetchClients("v2")
        try placeInPrefix()
        XCTAssertEqual(text(FileSystem.join(prefixSteam, "steamclient64.dll")), "v2steamclient64.dll")
    }

    func testThePrefixCopyIsReportedByADryRun() throws {
        fetchClients()
        let ops = Ops(dryRun: true, stderr: { _ in })
        try placeInPrefix(ops)
        XCTAssertTrue(ops.actions.contains("mkdir -p \(prefixSteam)"))
        XCTAssertTrue(ops.actions.contains("copy \(LegacyCompat.sourceDir(appSupport: appSupport))/steamclient.dll "
            + "\(prefixSteam)/steamclient.dll"))
        XCTAssertFalse(FileSystem.entryExists(prefixSteam))
    }

    func testTheLauncherPutsTheSteamclientDllsInThePrefix() {
        fetchClients()
        let context = makeContext(tmp, ["GLUON_APP_SUPPORT": appSupport, "SteamAppId": "5",
                                        "STEAM_COMPAT_DATA_PATH": FileSystem.join(tmp, "cd")])
        let ops = Ops(dryRun: true, stderr: { _ in })
        XCTAssertEqual(Launcher.main(argv: ["gluon", "run", "/nonexistent.exe"], ctx: context, ops: ops), 0)
        XCTAssertTrue(ops.actions.contains { $0.hasPrefix("copy ") && $0.hasSuffix("/Program Files (x86)/Steam/steamclient64.dll") })
    }

    func testTheLauncherPlacesTheFileWhenItPreparesAPrefix() {
        write(fetched, "valve")
        mkdir(library)
        let context = makeContext(tmp, ["GLUON_APP_SUPPORT": appSupport, "SteamAppId": "5",
                                        "STEAM_COMPAT_DATA_PATH": FileSystem.join(tmp, "cd"),
                                        "STEAM_COMPAT_INSTALL_PATH": installPath])
        let ops = Ops(dryRun: true, stderr: { _ in })
        XCTAssertEqual(Launcher.main(argv: ["gluon", "run", "/nonexistent.exe"], ctx: context, ops: ops), 0)
        XCTAssertTrue(ops.actions.contains("copy \(fetched) \(placed)"))
    }
}
