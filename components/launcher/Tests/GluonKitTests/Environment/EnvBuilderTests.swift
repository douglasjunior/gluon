import XCTest
@testable import GluonKit

final class EnvBuilderTests: XCTestCase {
    var tmp = ""
    override func setUp() { tmp = makeTemp() }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    private func quietOps() -> Ops { Ops(dryRun: true, stderr: { _ in }) }

    private func build(_ env: [String: String], variant: WineVariant = .codeWeavers) -> EnvBuilder.Result {
        let c = makeContext(tmp, env, variant: variant)
        return EnvBuilder.build(ctx: c, env: c.env, args: [], ops: quietOps())
    }

    private func envFor(_ extra: [String: String], variant: WineVariant = .codeWeavers) -> [String: String] {
        build(["SteamAppId": "845070"].merging(extra) { a, _ in a }, variant: variant).env
    }

    func testBackendsAndQuirksForWitcher3() {
        let r = build(["SteamAppId": "292030", "STEAM_COMPAT_DATA_PATH": FileSystem.join(tmp, "cd")])
        XCTAssertEqual(r.backends, Backends(d3d9: .wined3d, d3d11: .d3dmetal, d3d12: .d3dmetal))
        XCTAssertEqual(r.env["WINEPREFIX"], FileSystem.join(tmp, "cd", "pfx"))
        XCTAssertEqual(r.env["WINEMSYNC"], "1")
        XCTAssertEqual(r.env["WINEDEBUG"], "-all")
        // an exported value wins over the quirk, NO_QUIRKS skips it
        XCTAssertEqual(build(["SteamAppId": "292030", "GLUON_D3D11": "dxmt"]).backends.d3d11, .dxmt)
        XCTAssertEqual(build(["SteamAppId": "292030", "GLUON_NO_QUIRKS": "1"]).backends.d3d11, .dxmt)
    }

    func testAD3D12DetectedTitleRunsOnDxmtWhenItsProgramIs32Bit() throws {
        let game = FileSystem.join(tmp, "steamapps", "common", "Game")
        write(FileSystem.join(game, "bin", "Game_DX12.exe"))
        let exe = FileSystem.join(game, "Launcher", "Launcher.exe")
        try peHeaderFixture(machine: 0x014C, to: exe)
        let c = makeContext(tmp, ["SteamAppId": "1"])
        var stderr: [String] = []
        let r = EnvBuilder.build(ctx: c, env: c.env, args: [exe], ops: Ops(dryRun: true, stderr: { stderr.append($0) }))
        XCTAssertEqual(r.backends.d3d11, .dxmt)
        XCTAssertEqual(r.env["GLUON_RESOLVED"], r.backends.summary)
        XCTAssertTrue(stderr.contains("gluon: D3DMetal has no 32-bit support, using dxmt for D3D11\n"), "\(stderr)")

        let exe64 = FileSystem.join(game, "bin", "Game64.exe")
        try peHeaderFixture(machine: 0x8664, to: exe64)
        let r64 = EnvBuilder.build(ctx: c, env: c.env, args: [exe64], ops: quietOps())
        XCTAssertEqual(r64.backends.d3d11, .d3dmetal)
    }

    private func peHeaderFixture(machine: UInt16, to path: String) throws {
        var bytes = [UInt8](repeating: 0, count: 0x86)
        bytes[0] = 0x4D
        bytes[1] = 0x5A
        bytes[0x3C] = 0x80
        bytes.replaceSubrange(0x80..<0x84, with: [0x50, 0x45, 0, 0])
        bytes[0x84] = UInt8(machine & 0xFF)
        bytes[0x85] = UInt8(machine >> 8)
        try FileManager.default.createDirectory(atPath: FileSystem.dirname(path), withIntermediateDirectories: true)
        try Data(bytes).write(to: URL(fileURLWithPath: path))
    }

    func testSettingsFileSuppliesDefaultsAndEnvWins() {
        let sup = FileSystem.join(tmp, "support")
        write(FileSystem.join(sup, "settings.json"), #"{"overlayShim": false, "msync": false, "verboseLogging": true}"#)
        func env(_ extra: [String: String]) -> [String: String] {
            build(["SteamAppId": "845070", "GLUON_APP_SUPPORT": sup].merging(extra) { a, _ in a }).env
        }
        var e = env([:])
        XCTAssertNil(e["WINEMSYNC"])
        XCTAssertEqual(e["WINEDEBUG"], "err+all")
        XCTAssertEqual(e["GLUON_NO_OVERLAY_SHIM"], "1")
        e = env(["GLUON_MSYNC": "1", "GLUON_LOG": "2"])
        XCTAssertEqual(e["WINEMSYNC"], "1")
        XCTAssertEqual(e["WINEDEBUG"], "err+all,fixme+all")
        // wrong types and broken JSON are ignored
        write(FileSystem.join(sup, "settings.json"), #"{"msync": 0, "overlayShim": "no"}"#)
        XCTAssertEqual(env([:])["WINEMSYNC"], "1")
        write(FileSystem.join(sup, "settings.json"), "{")
        XCTAssertEqual(env([:])["WINEDEBUG"], "-all")
    }

    func testUpstreamVariantFallsBackAndHasNoMsync() {
        var msgs: [String] = []
        let c = makeContext(tmp, ["SteamAppId": "292030"], variant: .upstream)
        let r = EnvBuilder.build(ctx: c, env: c.env, args: [], ops: Ops(dryRun: true, stderr: { msgs.append($0) }))
        XCTAssertNil(r.env["WINEMSYNC"])
        XCTAssertEqual(r.backends.d3d11, .dxmt)
        XCTAssertEqual(r.backends.d3d12, .wined3d)
        XCTAssertEqual(msgs.count, 2)
    }

    func testBackendSelectionBuildsDllOverridesAndPaths() {
        let rt = FileSystem.join(tmp, "rt")
        var e = envFor([:])
        XCTAssertTrue(e["GLUON_RESOLVED"]!.hasPrefix("wined3d,dxmt,"))
        XCTAssertTrue(e["WINEDLLOVERRIDES"]!.contains("d3d11=b;d3d10core=b;dxgi=b;winemetal=b"))
        XCTAssertTrue(e["WINEDLLOVERRIDES"]!.contains("winedbg.exe=d"))
        XCTAssertTrue(e["WINEDLLOVERRIDES"]!.contains("mscoree,mshtml="))
        XCTAssertTrue(e["WINEDLLPATH"]!.contains(FileSystem.join(rt, "lib", "dxmt")))
        XCTAssertTrue(e["DYLD_FALLBACK_LIBRARY_PATH"]!.hasPrefix(FileSystem.join(rt, "lib")))
        // DXVK and vkd3d-proton need the KosmicKrisp Vulkan driver in the runtime.
        write(FileSystem.join(rt, "lib", "vulkan", "kosmickrisp_icd.json"), "{}")
        e = envFor(["GLUON_D3D11": "dxvk", "GLUON_D3D12": "vkd3d"])
        XCTAssertTrue(e["WINEDLLOVERRIDES"]!.contains("d3d11=n,b;d3d10core=n,b;dxgi=n,b"))
        XCTAssertTrue(e["WINEDLLOVERRIDES"]!.contains("d3d12=n,b;d3d12core=n,b"))
        XCTAssertEqual(e["GLUON_RESOLVED"], "wined3d,dxvk,vkd3d")
        // a user WINEDLLOVERRIDES is kept (appended) and an explicit winedbg override is respected
        e = envFor(["WINEDLLOVERRIDES": "winedbg.exe=e;foo=n"])
        XCTAssertTrue(e["WINEDLLOVERRIDES"]!.hasSuffix(";winedbg.exe=e;foo=n"))
        XCTAssertFalse(e["WINEDLLOVERRIDES"]!.contains("winedbg.exe=d"))
    }

    func testNoQuirksForUnlistedApps() {
        let r = build(["SteamAppId": "424242"])
        XCTAssertEqual(r.backends, Backends(d3d9: .wined3d, d3d11: .dxmt, d3d12: r.backends.d3d12))
        XCTAssertNil(Quirks.replaceExe(env: ["SteamAppId": "424242"], args: ["/g/REDprelauncher.exe"], stderr: { _ in }))
    }

    func testSteamClientIsLocatedUnderTheDefaultSteamFolder() {
        let mac = FileSystem.join(tmp, "home/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS")
        write(FileSystem.join(mac, "steamclient.dylib"))
        let e = envFor([:])
        XCTAssertEqual(e["STEAM_COMPAT_CLIENT_INSTALL_PATH"], mac)
        XCTAssertTrue(e["DYLD_FALLBACK_LIBRARY_PATH"]!.contains(mac))
    }

    func testOverlayShimAndGlFixNeedSteamInsertedLibraries() {
        let lib = FileSystem.join(tmp, "rt/lib")
        write(FileSystem.join(lib, "libgluon_overlay_shim.dylib"))
        write(FileSystem.join(lib, "libgluon_overlay_glfix.dylib"))
        XCTAssertNil(envFor([:])["GLUON_OVERLAY_SHIM"])
        var e = envFor(["STEAM_DYLD_INSERT_LIBRARIES": "/steam/overlay.dylib"])
        XCTAssertEqual(e["GLUON_OVERLAY_SHIM"], FileSystem.join(lib, "libgluon_overlay_shim.dylib"))
        XCTAssertEqual(e["STEAM_DYLD_INSERT_LIBRARIES"],
                       "/steam/overlay.dylib:" + FileSystem.join(lib, "libgluon_overlay_glfix.dylib"))
        e = envFor(["STEAM_DYLD_INSERT_LIBRARIES": "/steam/overlay.dylib", "GLUON_NO_OVERLAY_SHIM": "1",
                    "GLUON_OVERLAY_GLFIX": "0"])
        XCTAssertNil(e["GLUON_OVERLAY_SHIM"])
        XCTAssertEqual(e["STEAM_DYLD_INSERT_LIBRARIES"], "/steam/overlay.dylib")
    }

    func testSteamStatusFileDefaultsAndUserValueWins() {
        let defaultHome = FileSystem.join(tmp, "home")
        XCTAssertEqual(envFor([:])["GLUON_STEAM_STATUS_FILE"],
                       FileSystem.join(defaultHome, "Library/Application Support/gluon", Context.steamStatusFileName))
        let sup = FileSystem.join(tmp, "support")
        XCTAssertEqual(envFor(["GLUON_APP_SUPPORT": sup])["GLUON_STEAM_STATUS_FILE"],
                       FileSystem.join(sup, Context.steamStatusFileName))
        let custom = FileSystem.join(tmp, "custom-status.jsonl")
        XCTAssertEqual(envFor(["GLUON_STEAM_STATUS_FILE": custom])["GLUON_STEAM_STATUS_FILE"], custom)
    }
}
