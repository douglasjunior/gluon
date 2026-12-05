import XCTest
@testable import GluonKit

final class LauncherTests: XCTestCase {
    var tmp = ""
    override func setUp() { tmp = makeTemp() }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    func ctx(_ env: [String: String] = [:], variant: String = "cx") -> Context {
        let root = FS.join(tmp, "rt")
        mkdir(FS.join(root, "lib", "gptk", "wine"))
        return Context(root: root, env: env.merging(["HOME": FS.join(tmp, "home")]) { a, _ in a }, variant: variant, login: "tester")
    }

    func testPathHelpers() {
        XCTAssertEqual(FS.dirname("a/b/c.exe"), "a/b")
        XCTAssertEqual(FS.dirname("c.exe"), "")
        XCTAssertEqual(FS.dirname("/c.exe"), "/")
        XCTAssertEqual(FS.basename("a/b/"), "")
        XCTAssertEqual(FS.join("", "bin", "x"), "bin/x")
        XCTAssertEqual(FS.join("a/", "b"), "a/b")
        XCTAssertEqual(FS.join("a", "/b"), "/b")
        XCTAssertEqual(FS.normpath("/a/./b/../c//d"), "/a/c/d")
        XCTAssertEqual(FS.normpath("../a"), "../a")
        XCTAssertEqual(FS.relpath("/p/AppData/Roaming", start: "/p"), "AppData/Roaming")
        XCTAssertEqual(FS.relpath("/p/Documents", start: "/p/Local Settings"), "../Documents")
    }

    func testRealpathResolvesSymlinksAndMissingTails() {
        mkdir(FS.join(tmp, "real"))
        link("real", FS.join(tmp, "l"))
        XCTAssertEqual(FS.realpath(FS.join(tmp, "l/missing/x")), FS.join(tmp, "real/missing/x"))
        XCTAssertEqual(FS.realpath(FS.join(tmp, "l/../real")), FS.join(tmp, "real"))
    }

    func testBackendsAndQuirksForWitcher3() {
        let c = ctx(["SteamAppId": "292030", "STEAM_COMPAT_DATA_PATH": FS.join(tmp, "cd")])
        let r = EnvBuilder.build(ctx: c, env: c.env, args: [], ops: Ops(dryRun: true, stderr: { _ in }))
        XCTAssertEqual(r.backends, Backends(d3d9: "wined3d", d3d11: "d3dmetal", d3d12: "d3dmetal"))
        XCTAssertEqual(r.env["WINEPREFIX"], FS.join(tmp, "cd", "pfx"))
        XCTAssertEqual(r.env["WINEMSYNC"], "1")
        XCTAssertEqual(r.env["WINEDEBUG"], "-all")
        // an exported value wins over the quirk, NO_QUIRKS skips it
        let c2 = ctx(["SteamAppId": "292030", "GLUON_D3D11": "dxmt"])
        XCTAssertEqual(EnvBuilder.build(ctx: c2, env: c2.env, args: [], ops: Ops(dryRun: true, stderr: { _ in })).backends.d3d11, "dxmt")
        let c3 = ctx(["SteamAppId": "292030", "GLUON_NO_QUIRKS": "1"])
        XCTAssertEqual(EnvBuilder.build(ctx: c3, env: c3.env, args: [], ops: Ops(dryRun: true, stderr: { _ in })).backends.d3d11, "dxmt")
    }

    func testSettingsFileSuppliesDefaultsAndEnvWins() {
        let sup = FS.join(tmp, "support")
        write(FS.join(sup, "settings.json"), #"{"overlayShim": false, "msync": false, "verboseLogging": true}"#)
        func build(_ extra: [String: String]) -> [String: String] {
            let c = ctx(["SteamAppId": "845070", "GLUON_APP_SUPPORT": sup].merging(extra) { a, _ in a })
            return EnvBuilder.build(ctx: c, env: c.env, args: [], ops: Ops(dryRun: true, stderr: { _ in })).env
        }
        var e = build([:])
        XCTAssertNil(e["WINEMSYNC"])
        XCTAssertEqual(e["WINEDEBUG"], "err+all")
        XCTAssertEqual(e["GLUON_NO_OVERLAY_SHIM"], "1")
        e = build(["GLUON_MSYNC": "1", "GLUON_LOG": "2"])
        XCTAssertEqual(e["WINEMSYNC"], "1")
        XCTAssertEqual(e["WINEDEBUG"], "err+all,fixme+all")
        // wrong types and broken JSON are ignored
        write(FS.join(sup, "settings.json"), #"{"msync": 0, "overlayShim": "no"}"#)
        XCTAssertEqual(build([:])["WINEMSYNC"], "1")
        write(FS.join(sup, "settings.json"), "{")
        XCTAssertEqual(build([:])["WINEDEBUG"], "-all")
    }

    func testUpstreamVariantFallsBackAndHasNoMsync() {
        var msgs: [String] = []
        let c = ctx(["SteamAppId": "292030"], variant: "upstream")
        let r = EnvBuilder.build(ctx: c, env: c.env, args: [], ops: Ops(dryRun: true, stderr: { msgs.append($0) }))
        XCTAssertNil(r.env["WINEMSYNC"])
        XCTAssertEqual(r.backends.d3d11, "dxmt")
        XCTAssertEqual(r.backends.d3d12, "wined3d")
        XCTAssertEqual(msgs.count, 2)
    }

    func testExeReplaceKeepsArgsAndCwd() {
        let g = FS.join(tmp, "Witcher3")
        write(FS.join(g, "REDprelauncher.exe")); write(FS.join(g, "bin/x64_dx12/witcher3.exe"))
        var msg = ""
        let r = Quirks.replaceExe(env: ["SteamAppId": "292030"], args: [FS.join(g, "REDprelauncher.exe"), "-a", "b c"], stderr: { msg += $0 })
        XCTAssertEqual(r.args, [FS.join(g, "bin/x64_dx12/witcher3.exe"), "-a", "b c"])
        XCTAssertEqual(r.cwd, FS.join(g, "bin/x64_dx12"))
        XCTAssertTrue(msg.hasPrefix("gluon: exe_replace "))
        XCTAssertNil(Quirks.replaceExe(env: ["SteamAppId": "1"], args: [FS.join(g, "REDprelauncher.exe")], stderr: { _ in }).cwd)
    }

    func testD3D12ScanAndCache() {
        let home = FS.join(tmp, "home")
        let root = FS.join(tmp, "steam/steamapps/common/G")
        write(FS.join(root, "g.exe")); write(FS.join(root, "Engine/Binaries/d3d12core.dll"))
        XCTAssertEqual(D3D12Detector.scan(exe: FS.join(root, "g.exe")), "Engine/Binaries/d3d12core.dll")
        let c = Context(root: FS.join(tmp, "rt"), env: ["HOME": home], variant: "cx", login: "t")
        let ops = Ops(stderr: { _ in })
        XCTAssertEqual(D3D12Detector.detect(ctx: c, env: ["SteamAppId": "9"], exe: FS.join(root, "g.exe"), ops: ops), "Engine/Binaries/d3d12core.dll")
        let cache = FS.join(home, "Library/Caches/gluon/d3d12/9.json")
        XCTAssertTrue(FS.isFile(cache))
        // the cache is valid JSON with the detection reason and a 3-element key
        let obj = try! JSONSerialization.jsonObject(with: Data(FS.readBytes(cache)!)) as! [String: Any]
        XCTAssertEqual(obj["reason"] as? String, "Engine/Binaries/d3d12core.dll")
        XCTAssertEqual((obj["key"] as! [Any]).count, 3)
        // a poisoned cache with the right key is trusted (proves the cached path is used)
        var poisoned = String(decoding: FS.readBytes(cache)!, as: UTF8.self)
        poisoned = poisoned.replacingOccurrences(of: "Engine/Binaries/d3d12core.dll", with: "cached")
        write(cache, poisoned)
        XCTAssertEqual(D3D12Detector.detect(ctx: c, env: ["SteamAppId": "9"], exe: FS.join(root, "g.exe"), ops: ops), "cached")
    }

    func testUnrealIniDetection() {
        XCTAssertTrue(D3D12Detector.matchesUEDx12(Array("x\r\nDefaultGraphicsRHI = DefaultGraphicsRHI_DX12\r\n".utf8)))
        XCTAssertTrue(D3D12Detector.matchesUEDx12(Array("defaultgraphicsrhi=DEFAULTGRAPHICSRHI_dx12".utf8)))
        XCTAssertFalse(D3D12Detector.matchesUEDx12(Array("DefaultGraphicsRHI=DefaultGraphicsRHI_DX11".utf8)))
    }

    func testDryRunNeverTouchesTheFilesystem() {
        let prefix = FS.join(tmp, "cd/pfx")
        let c = ctx(["SteamAppId": "5", "STEAM_COMPAT_DATA_PATH": FS.join(tmp, "cd")])
        let ops = Ops(dryRun: true, stderr: { _ in })
        let rc = Launcher.main(argv: ["gluon", "run", "/nonexistent.exe"], ctx: c, ops: ops)
        XCTAssertEqual(rc, 0)
        XCTAssertFalse(FS.exists(prefix))
        XCTAssertFalse(FS.exists(FS.join(tmp, "home")))
        XCTAssertTrue(ops.actions.contains { $0.hasPrefix("mkdir -p") && $0.hasSuffix("cd/pfx") })
        XCTAssertTrue(ops.actions.contains { $0.contains("wineboot -u") })
    }

    func envFor(_ extra: [String: String], variant: String = "cx") -> [String: String] {
        let c = ctx(["SteamAppId": "845070"].merging(extra) { a, _ in a }, variant: variant)
        return EnvBuilder.build(ctx: c, env: c.env, args: [], ops: Ops(dryRun: true, stderr: { _ in })).env
    }

    func testBackendSelectionBuildsDllOverridesAndPaths() {
        let rt = FS.join(tmp, "rt")
        var e = envFor([:])
        XCTAssertTrue(e["GLUON_RESOLVED"]!.hasPrefix("wined3d,dxmt,"))
        XCTAssertTrue(e["WINEDLLOVERRIDES"]!.contains("d3d11=b;d3d10core=b;dxgi=b;winemetal=b"))
        XCTAssertTrue(e["WINEDLLOVERRIDES"]!.contains("winedbg.exe=d"))
        XCTAssertTrue(e["WINEDLLOVERRIDES"]!.contains("mscoree,mshtml="))
        XCTAssertTrue(e["WINEDLLPATH"]!.contains(FS.join(rt, "lib", "dxmt")))
        XCTAssertTrue(e["DYLD_FALLBACK_LIBRARY_PATH"]!.hasPrefix(FS.join(rt, "lib")))
        e = envFor(["GLUON_D3D11": "dxvk", "GLUON_D3D12": "vkd3d"])
        XCTAssertTrue(e["WINEDLLOVERRIDES"]!.contains("d3d11=n,b;d3d10core=n,b;dxgi=n,b"))
        XCTAssertTrue(e["WINEDLLOVERRIDES"]!.contains("d3d12=n,b;d3d12core=n,b"))
        XCTAssertEqual(e["GLUON_RESOLVED"], "wined3d,dxvk,vkd3d")
        // a user WINEDLLOVERRIDES is kept (appended) and an explicit winedbg override is respected
        e = envFor(["WINEDLLOVERRIDES": "winedbg.exe=e;foo=n"])
        XCTAssertTrue(e["WINEDLLOVERRIDES"]!.hasSuffix(";winedbg.exe=e;foo=n"))
        XCTAssertFalse(e["WINEDLLOVERRIDES"]!.contains("winedbg.exe=d"))
    }

    func testVerbsAndUsage() {
        let c = ctx()
        var out: [String] = []
        let ops = Ops(dryRun: true, stderr: { out.append($0) })
        XCTAssertEqual(Launcher.main(argv: ["gluon"], ctx: c, ops: ops), 2)
        XCTAssertTrue(out.last!.contains("waitforexitandrun"))
        XCTAssertEqual(Launcher.main(argv: ["gluon", "frobnicate", "a"], ctx: c, ops: ops), 2)
        XCTAssertEqual(out.last, "gluon: unknown verb frobnicate\n")
        XCTAssertEqual(Launcher.main(argv: ["gluon", "getcompatpath", "/x y"], ctx: c, ops: ops), 0)
        XCTAssertEqual(Launcher.main(argv: ["gluon", "getnativepath", "C:\\x"], ctx: c, ops: ops), 0)
    }

    func testNoQuirksForUnlistedApps() {
        let c = ctx(["SteamAppId": "424242"])
        let r = EnvBuilder.build(ctx: c, env: c.env, args: [], ops: Ops(dryRun: true, stderr: { _ in }))
        XCTAssertEqual(r.backends, Backends(d3d9: "wined3d", d3d11: "dxmt", d3d12: r.backends.d3d12))
        let rep = Quirks.replaceExe(env: ["SteamAppId": "424242"], args: ["/g/REDprelauncher.exe"], stderr: { _ in })
        XCTAssertEqual(rep.args, ["/g/REDprelauncher.exe"])
        XCTAssertNil(rep.cwd)
    }
}
