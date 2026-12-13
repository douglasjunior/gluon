import XCTest
@testable import GluonKit

final class PrefixSetupTests: XCTestCase {
    private func backends(_ d3d9: Backend, _ d3d11: Backend, _ d3d12: Backend) -> Backends {
        Backends(d3d9: d3d9, d3d11: d3d11, d3d12: d3d12)
    }

    func testBackendDllSetsFollowTheChosenBackends() {
        XCTAssertEqual(PrefixSetup.backendDlls(for: backends(.wined3d, .d3dmetal, .d3dmetal)), [])
        XCTAssertEqual(PrefixSetup.backendDlls(for: backends(.wined3d, .dxmt, .wined3d)),
                       [.init(libSubdir: "dxmt", names: ["d3d11", "d3d10core", "dxgi", "winemetal"])])
        XCTAssertEqual(PrefixSetup.backendDlls(for: backends(.dxvk, .dxvk, .vkd3d)), [
            .init(libSubdir: "dxvk", names: ["d3d11", "d3d10core", "dxgi"]),
            .init(libSubdir: "dxvk", names: ["d3d9"]),
            .init(libSubdir: "vkd3d-proton", names: ["d3d12", "d3d12core"]),
        ])
    }

    func testInstallDllsCopiesBothArchitectures() throws {
        let tmp = makeTemp()
        defer { try? FileManager.default.removeItem(atPath: tmp) }
        let prefix = FileSystem.join(tmp, "pfx"), src = FileSystem.join(tmp, "src")
        let system32 = FileSystem.join(prefix, "drive_c/windows/system32")
        let syswow64 = FileSystem.join(prefix, "drive_c/windows/syswow64")
        mkdir(system32); mkdir(syswow64)
        write(FileSystem.join(src, "x64/d3d11.dll"), "64"); write(FileSystem.join(src, "x32/d3d11.dll"), "32")
        try PrefixSetup.installDlls(prefix: prefix, srcdir: src, names: ["d3d11", "missing"], ops: Ops(stderr: { _ in }))
        func text(_ path: String) -> String { String(decoding: FileSystem.readBytes(path) ?? [], as: UTF8.self) }
        XCTAssertEqual(text(FileSystem.join(system32, "d3d11.dll")), "64")
        XCTAssertEqual(text(FileSystem.join(syswow64, "d3d11.dll")), "32")
        XCTAssertFalse(FileSystem.exists(FileSystem.join(system32, "missing.dll")))
    }

    // MARK: Valve's steamclient DLLs

    private func withPlacementFixture(_ body: (_ tmp: String, _ appSupport: String, _ prefix: String) throws -> Void) rethrows {
        let tmp = makeTemp()
        defer { try? FileManager.default.removeItem(atPath: tmp) }
        try body(tmp, FileSystem.join(tmp, "support"), FileSystem.join(tmp, "pfx"))
    }

    private func fetch(_ appSupport: String, _ names: [String], _ text: String = "valve") {
        for name in names { write(FileSystem.join(LegacyCompat.sourceDir(appSupport: appSupport), name), text + name) }
    }

    private func text(_ path: String) -> String? { FileSystem.readBytes(path).map { String(decoding: $0, as: UTF8.self) } }

    func testTheSteamFolderOfThePrefixIsTheWindowsPathAndTheHostFolderThatHoldsIt() {
        XCTAssertEqual(PrefixSetup.steamFolder, #"C:\Program Files (x86)\Steam"#)
        XCTAssertEqual(PrefixSetup.steamFolderInPrefix, "drive_c/Program Files (x86)/Steam")
    }

    func testTheFetchedSteamclientDllsAreCopiedIntoThePrefixAndNothingIsRecorded() {
        withPlacementFixture { _, appSupport, prefix in
            fetch(appSupport, ["steamclient.dll", "steamclient64.dll", "Steam.dll"])
            let result = PrefixSetup.placeSteamClients(appSupport: appSupport, prefix: prefix, ops: Ops(stderr: { _ in }))
            let folder = FileSystem.join(prefix, PrefixSetup.steamFolderInPrefix)
            XCTAssertEqual(result, .init(placed: ["steamclient.dll", "steamclient64.dll"], failed: false))
            XCTAssertEqual(text(FileSystem.join(folder, "steamclient.dll")), "valvesteamclient.dll")
            XCTAssertEqual(text(FileSystem.join(folder, "steamclient64.dll")), "valvesteamclient64.dll")
            XCTAssertFalse(FileSystem.entryExists(FileSystem.join(folder, "Steam.dll")))
            XCTAssertEqual(LegacyCompat.placements(appSupport: appSupport), [])
        }
    }

    func testACopyAlwaysReplacesWhatIsThereEvenWithTheSameSizeAndTime() {
        withPlacementFixture { _, appSupport, prefix in
            let date = Date(timeIntervalSince1970: 1_700_000_000)
            let source = FileSystem.join(LegacyCompat.sourceDir(appSupport: appSupport), "steamclient.dll")
            let destination = FileSystem.join(prefix, PrefixSetup.steamFolderInPrefix, "steamclient.dll")
            write(source, "v2", mtime: date)
            write(destination, "v1", mtime: date)
            _ = PrefixSetup.placeSteamClients(appSupport: appSupport, prefix: prefix, ops: Ops(stderr: { _ in }))
            XCTAssertEqual(text(destination), "v2")
        }
    }

    func testACopyOfAFileTheFetchNoLongerHoldsIsRemoved() {
        withPlacementFixture { _, appSupport, prefix in
            let folder = FileSystem.join(prefix, PrefixSetup.steamFolderInPrefix)
            write(FileSystem.join(folder, "steamclient64.dll"), "stale")
            write(FileSystem.join(folder, "unrelated.dll"), "not ours")
            fetch(appSupport, ["steamclient.dll"])
            let result = PrefixSetup.placeSteamClients(appSupport: appSupport, prefix: prefix, ops: Ops(stderr: { _ in }))
            XCTAssertEqual(result, .init(placed: ["steamclient.dll"], failed: false))
            XCTAssertFalse(FileSystem.entryExists(FileSystem.join(folder, "steamclient64.dll")))
            XCTAssertTrue(FileSystem.isFile(FileSystem.join(folder, "unrelated.dll")))
        }
    }

    func testNothingFetchedLeavesThePrefixUntouched() {
        withPlacementFixture { _, appSupport, prefix in
            let ops = Ops(dryRun: true, stderr: { _ in })
            XCTAssertEqual(PrefixSetup.placeSteamClients(appSupport: appSupport, prefix: prefix, ops: ops), .init())
            XCTAssertEqual(ops.actions, [])
        }
    }

    func testADryRunReportsTheCopiesAndWritesNothing() {
        withPlacementFixture { _, appSupport, prefix in
            fetch(appSupport, ["steamclient.dll"])
            let ops = Ops(dryRun: true, stderr: { _ in })
            let result = PrefixSetup.placeSteamClients(appSupport: appSupport, prefix: prefix, ops: ops)
            let folder = FileSystem.join(prefix, PrefixSetup.steamFolderInPrefix)
            XCTAssertEqual(result.placed, ["steamclient.dll"])
            XCTAssertEqual(ops.actions, ["mkdir -p \(folder)",
                                         "copy \(LegacyCompat.sourceDir(appSupport: appSupport))/steamclient.dll "
                                             + "\(folder)/steamclient.dll"])
            XCTAssertFalse(FileSystem.entryExists(folder))
        }
    }

    func testAFileThatCannotBeCopiedIsANoticeAndIsNotPlacedWhileTheOtherIs() {
        withPlacementFixture { _, appSupport, prefix in
            fetch(appSupport, ["steamclient.dll", "steamclient64.dll"])
            let folder = FileSystem.join(prefix, PrefixSetup.steamFolderInPrefix)
            mkdir(FileSystem.join(folder, "steamclient.dll"))  // a folder where the file goes: its copy fails
            var notices: [String] = []
            let result = PrefixSetup.placeSteamClients(appSupport: appSupport, prefix: prefix,
                                                       ops: Ops(stderr: { notices.append($0) }))
            XCTAssertEqual(result, .init(placed: ["steamclient64.dll"], failed: true))
            XCTAssertEqual(notices.count, 1)
            XCTAssertTrue(notices[0].hasPrefix("gluon: could not update steamclient.dll in \(folder)"))
        }
    }

    func testPreparingAPrefixDecidesTheDllsActiveProcessNamesFromWhatItPlaced() throws {
        try withPlacementFixture { tmp, appSupport, prefix in
            fetch(appSupport, ["steamclient64.dll"])
            mkdir(FileSystem.join(prefix, "drive_c"))
            let context = makeContext(tmp, ["GLUON_APP_SUPPORT": appSupport, "SteamAppId": "5"])
            let request = PrefixSetup.Request(ctx: context, env: context.env, wine: ["/nonexistent-wine"], prefix: prefix,
                                              backends: Backends(d3d9: .wined3d, d3d11: .wined3d, d3d12: .wined3d))
            let outcome = try PrefixSetup.prepare(request, ops: Ops(stderr: { _ in }, runner: { _, _, _ in 0 }))
            XCTAssertEqual(outcome.activeProcessDlls.dll64, PrefixSetup.steamFolder + #"\steamclient64.dll"#)
            XCTAssertEqual(outcome.activeProcessDlls.dll32, ActiveProcessDlls.lsteamclient.dll32)
            XCTAssertFalse(outcome.legacyCompatFailed)
        }
    }
}
