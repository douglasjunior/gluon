import XCTest
@testable import GluonKit

final class D3D12DetectorTests: XCTestCase {
    var tmp = ""
    override func setUp() { tmp = makeTemp() }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    func testScanAndCache() {
        let home = FileSystem.join(tmp, "home")
        let root = FileSystem.join(tmp, "steam/steamapps/common/G")
        write(FileSystem.join(root, "g.exe")); write(FileSystem.join(root, "Engine/Binaries/d3d12core.dll"))
        XCTAssertEqual(D3D12Detector.scan(exe: FileSystem.join(root, "g.exe")), "Engine/Binaries/d3d12core.dll")
        let c = Context(root: FileSystem.join(tmp, "rt"), env: ["HOME": home], variant: .cx, variantSource: .fallback, login: "t")
        let ops = testOps(stderr: { _ in })
        let exe = FileSystem.join(root, "g.exe")
        XCTAssertEqual(D3D12Detector.detect(cacheDir: c.cacheDir, env: ["SteamAppId": "9"], exe: exe, ops: ops),
                       "Engine/Binaries/d3d12core.dll")
        let cache = FileSystem.join(home, "Library/Caches/gluon/d3d12/9.json")
        XCTAssertTrue(FileSystem.isFile(cache))
        // the cache records the reason with what it is valid for
        let obj = try! JSONSerialization.jsonObject(with: Data(FileSystem.readBytes(cache)!)) as! [String: Any]
        XCTAssertEqual(obj["reason"] as? String, "Engine/Binaries/d3d12core.dll")
        XCTAssertEqual(obj["exe"] as? String, exe)
        XCTAssertNotNil(obj["rootMtime"] as? Double)
        XCTAssertNotNil(obj["exeMtime"] as? Double)
        // a poisoned cache with the right key is trusted (proves the cached path is used)
        var poisoned = String(decoding: FileSystem.readBytes(cache)!, as: UTF8.self)
        poisoned = poisoned.replacingOccurrences(of: "Engine/Binaries/d3d12core.dll", with: "cached")
        write(cache, poisoned)
        XCTAssertEqual(D3D12Detector.detect(cacheDir: c.cacheDir, env: ["SteamAppId": "9"], exe: exe, ops: ops), "cached")
    }

    func testUnrealIniDetection() {
        XCTAssertTrue(D3D12Detector.matchesUEDx12(Array("x\r\nDefaultGraphicsRHI = DefaultGraphicsRHI_DX12\r\n".utf8)))
        XCTAssertTrue(D3D12Detector.matchesUEDx12(Array("defaultgraphicsrhi=DEFAULTGRAPHICSRHI_dx12".utf8)))
        XCTAssertFalse(D3D12Detector.matchesUEDx12(Array("DefaultGraphicsRHI=DefaultGraphicsRHI_DX11".utf8)))
        XCTAssertFalse(D3D12Detector.matchesUEDx12(Array("DefaultGraphicsRHI".utf8)))
        XCTAssertFalse(D3D12Detector.matchesUEDx12([]))
    }

    func testNameHints() {
        XCTAssertTrue(D3D12Detector.hint("bin_DX12"))
        XCTAssertTrue(D3D12Detector.hint("D3D_12.dll"))
        XCTAssertFalse(D3D12Detector.hint("d3d11.dll"))
    }

    func testGameRootIsTheSteamInstallDirectory() {
        XCTAssertEqual(D3D12Detector.gameRoot("/s/steamapps/common/Game/bin/x64/g.exe"), "/s/steamapps/common/Game")
        XCTAssertEqual(D3D12Detector.gameRoot("/elsewhere/Game/g.exe"), "/elsewhere/Game")
        // the exe directly below common is not inside a game folder
        XCTAssertEqual(D3D12Detector.gameRoot("/s/steamapps/common/g.exe"), "/s/steamapps/common")
    }

    func testRendererRequestFollowsEngineSwitches() {
        func request(_ args: [String]) -> D3D12Detector.RendererRequest? {
            D3D12Detector.rendererRequest(in: args[...])
        }
        XCTAssertEqual(request(["-nohmd", "-DX12"]), .direct3D12(argument: "-DX12"))
        XCTAssertEqual(request(["-d3d12"]), .direct3D12(argument: "-d3d12"))
        XCTAssertEqual(request(["-force-d3d12"]), .direct3D12(argument: "-force-d3d12"))
        XCTAssertEqual(request(["-force-d3d11"]), .direct3D11)
        XCTAssertNil(request(["-dx12x", "dx12", "/dx12", "-windowed"]))
        XCTAssertNil(request([]))
    }

    func testConflictingSwitchesAreResolvedByTheLastOne() {
        // Gluon's own rule, not a claim about how any engine parses its command line
        XCTAssertEqual(D3D12Detector.rendererRequest(in: ["-dx12", "-dx11"][...]), .direct3D11)
        XCTAssertEqual(D3D12Detector.rendererRequest(in: ["-dx11", "-dx12"][...]), .direct3D12(argument: "-dx12"))
    }
}
