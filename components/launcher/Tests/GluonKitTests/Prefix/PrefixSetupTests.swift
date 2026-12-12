import XCTest
@testable import GluonKit

final class PrefixSetupTests: XCTestCase {
    private func backends(_ d3d9: Backend, _ d3d11: Backend, _ d3d12: Backend) -> Backends {
        Backends(d3d9: d3d9, d3d11: d3d11, d3d12: d3d12)
    }

    func testOnlyLsteamclientIsCopiedBecauseValvesSteamclientDllsComeFromTheFetch() {
        XCTAssertEqual(PrefixSetup.steamClientDlls, .init(libSubdir: "wine", names: ["lsteamclient"]))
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
}
