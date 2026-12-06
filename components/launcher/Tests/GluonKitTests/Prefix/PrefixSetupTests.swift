import XCTest
@testable import GluonKit

final class PrefixSetupTests: XCTestCase {
    private func backends(_ d3d9: String, _ d3d11: String, _ d3d12: String) -> Backends {
        Backends(d3d9: d3d9, d3d11: d3d11, d3d12: d3d12)
    }

    func testBackendDllSetsFollowTheChosenBackends() {
        XCTAssertEqual(PrefixSetup.backendDlls(for: backends("wined3d", "d3dmetal", "d3dmetal")), [])
        XCTAssertEqual(PrefixSetup.backendDlls(for: backends("wined3d", "dxmt", "wined3d")),
                       [.init(libSubdir: "dxmt", names: ["d3d11", "d3d10core", "dxgi", "winemetal"])])
        XCTAssertEqual(PrefixSetup.backendDlls(for: backends("dxvk", "dxvk", "vkd3d")), [
            .init(libSubdir: "dxvk", names: ["d3d11", "d3d10core", "dxgi"]),
            .init(libSubdir: "dxvk", names: ["d3d9"]),
            .init(libSubdir: "vkd3d-proton", names: ["d3d12", "d3d12core"]),
        ])
    }

    func testInstallDllsCopiesBothArchitectures() throws {
        let tmp = makeTemp()
        defer { try? FileManager.default.removeItem(atPath: tmp) }
        let prefix = FS.join(tmp, "pfx"), src = FS.join(tmp, "src")
        let system32 = FS.join(prefix, "drive_c/windows/system32")
        let syswow64 = FS.join(prefix, "drive_c/windows/syswow64")
        mkdir(system32); mkdir(syswow64)
        write(FS.join(src, "x64/d3d11.dll"), "64"); write(FS.join(src, "x32/d3d11.dll"), "32")
        try PrefixSetup.installDlls(prefix: prefix, srcdir: src, names: ["d3d11", "missing"], ops: Ops(stderr: { _ in }))
        func text(_ path: String) -> String { String(decoding: FS.readBytes(path) ?? [], as: UTF8.self) }
        XCTAssertEqual(text(FS.join(system32, "d3d11.dll")), "64")
        XCTAssertEqual(text(FS.join(syswow64, "d3d11.dll")), "32")
        XCTAssertFalse(FS.exists(FS.join(system32, "missing.dll")))
    }
}
