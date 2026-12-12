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
        let c = Context(root: FileSystem.join(tmp, "rt"), env: ["HOME": home], variant: .codeWeavers, login: "t")
        let ops = Ops(stderr: { _ in })
        let exe = FileSystem.join(root, "g.exe")
        XCTAssertEqual(D3D12Detector.detect(ctx: c, env: ["SteamAppId": "9"], exe: exe, ops: ops),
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
        XCTAssertEqual(D3D12Detector.detect(ctx: c, env: ["SteamAppId": "9"], exe: exe, ops: ops), "cached")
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

    func testRequestedDirect3DFollowsEngineSwitches() {
        func request(_ args: [String]) -> String {
            guard let found = D3D12Detector.requestedDirect3D(arguments: args[...]) else { return "none" }
            return found.is12 ? "12 \(found.switch)" : "11 \(found.switch)"
        }
        XCTAssertEqual(request(["-nohmd", "-DX12"]), "12 -DX12")
        XCTAssertEqual(request(["-d3d12"]), "12 -d3d12")
        XCTAssertEqual(request(["-force-d3d12"]), "12 -force-d3d12")
        XCTAssertEqual(request(["-force-d3d11"]), "11 -force-d3d11")
        XCTAssertEqual(request(["-dx12", "-dx11"]), "11 -dx11")
        XCTAssertEqual(request(["-dx12x", "dx12", "-windowed"]), "none")
        XCTAssertEqual(request([]), "none")
    }
}
