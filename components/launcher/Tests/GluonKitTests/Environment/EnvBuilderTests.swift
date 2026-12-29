import XCTest
@testable import GluonKit

final class EnvBuilderTests: XCTestCase {
    var tmp = ""
    override func setUp() { tmp = makeTemp() }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    private func quietOps() -> Ops { testOps(dryRun: true, stderr: { _ in }) }

    private func build(_ env: [String: String], variant: WineVariant = .cx) -> EnvBuilder.Result {
        let c = makeContext(tmp, env, variant: variant)
        return EnvBuilder.build(ctx: c, env: c.env, ops: quietOps())
    }

    private func envFor(_ extra: [String: String], variant: WineVariant = .cx) -> [String: String] {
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

    func testSettingsFileSuppliesDefaultsAndEnvWins() {
        let sup = FileSystem.join(tmp, "support")
        write(FileSystem.join(sup, "settings.json"), #"{"overlayShim": false, "msync": false, "verboseLogging": true, "performanceHud": true}"#)
        func env(_ extra: [String: String]) -> [String: String] {
            build(["SteamAppId": "845070", "GLUON_APP_SUPPORT": sup].merging(extra) { a, _ in a }).env
        }
        var e = env([:])
        XCTAssertNil(e["WINEMSYNC"])
        XCTAssertEqual(e["WINEDEBUG"], "err+all")
        XCTAssertEqual(e["GLUON_NO_OVERLAY_SHIM"], "1")
        XCTAssertEqual(e["MTL_HUD_ENABLED"], "1")
        e = env(["GLUON_MSYNC": "1", "GLUON_LOG": "2", "MTL_HUD_ENABLED": "0"])
        XCTAssertEqual(e["WINEMSYNC"], "1")
        XCTAssertEqual(e["WINEDEBUG"], "err+all,fixme+all")
        XCTAssertEqual(e["MTL_HUD_ENABLED"], "0")
        // wrong types and broken JSON are ignored
        write(FileSystem.join(sup, "settings.json"), #"{"msync": 0, "overlayShim": "no"}"#)
        XCTAssertEqual(env([:])["WINEMSYNC"], "1")
        write(FileSystem.join(sup, "settings.json"), "{")
        XCTAssertEqual(env([:])["WINEDEBUG"], "-all")
    }

    func testTheArm64VariantFallsBackFromD3DMetalAndHasNoMsync() {
        var msgs: [String] = []
        let c = makeContext(tmp, ["SteamAppId": "292030"], variant: .arm64)
        let r = EnvBuilder.build(ctx: c, env: c.env, ops: testOps(dryRun: true, stderr: { msgs.append($0) }))
        XCTAssertNil(r.env["WINEMSYNC"])
        XCTAssertEqual(r.backends.d3d11, .dxmt)
        XCTAssertEqual(r.backends.d3d12, .wined3d)
        XCTAssertEqual(msgs.count, 2)
    }

    func testD3D11OnD3DMetalGivesThirtyTwoBitProcessesDxmtOnCx() {
        let gptkWine = FileSystem.join(tmp, "gptk", "wine")
        let dxmt = FileSystem.join(tmp, "rt", "lib", "dxmt")
        let e = envFor(["GLUON_D3D11": "d3dmetal", "GLUON_D3D12": "d3dmetal"])
        XCTAssertEqual(e["GLUON_RESOLVED"], "wined3d,d3dmetal,d3dmetal")
        // the GPTK has no i386 directory: 64-bit processes find D3DMetal first, 32-bit ones fall through to DXMT
        XCTAssertEqual(e["WINEDLLPATH"], [gptkWine, dxmt].joined(separator: ":"))
        XCTAssertTrue(e["WINEDLLOVERRIDES"]!.contains("d3d11=b;dxgi=b;d3d10core=b;winemetal=b"))
    }

    func testTheArm64VariantNeverPutsTheGPTKOnTheDllPath() {
        let e = envFor(["GLUON_D3D11": "d3dmetal", "GLUON_D3D12": "d3dmetal"], variant: .arm64)
        XCTAssertEqual(e["WINEDLLPATH"], FileSystem.join(tmp, "rt", "lib", "dxmt"))
    }

    func testBackendSelectionBuildsDllOverridesAndPaths() {
        let rt = FileSystem.join(tmp, "rt")
        var e = envFor([:])
        XCTAssertTrue(e["GLUON_RESOLVED"]!.hasPrefix("wined3d,dxmt,"))
        XCTAssertTrue(e["WINEDLLOVERRIDES"]!.contains("d3d11=b;d3d10core=b;dxgi=b;winemetal=b"))
        XCTAssertFalse(e["WINEDLLOVERRIDES"]!.contains("winedbg"), "a crash must reach Wine's debugger")
        // Every runtime ships Wine Mono and Wine Gecko, so no add-on DLL (mscoree, mshtml) is disabled.
        XCTAssertFalse(e["WINEDLLOVERRIDES"]!.contains("mscoree"))
        XCTAssertFalse(e["WINEDLLOVERRIDES"]!.contains("mshtml"))
        XCTAssertTrue(e["WINEDLLPATH"]!.contains(FileSystem.join(rt, "lib", "dxmt")))
        XCTAssertTrue(e["DYLD_FALLBACK_LIBRARY_PATH"]!.hasPrefix(FileSystem.join(rt, "lib")))
        // DXVK and vkd3d-proton need the KosmicKrisp Vulkan driver in the runtime.
        write(FileSystem.join(rt, "lib", "vulkan", "kosmickrisp_icd.json"), "{}")
        e = envFor(["GLUON_D3D11": "dxvk", "GLUON_D3D12": "vkd3d"])
        XCTAssertTrue(e["WINEDLLOVERRIDES"]!.contains("d3d11=n,b;d3d10core=n,b;dxgi=n,b"))
        XCTAssertTrue(e["WINEDLLOVERRIDES"]!.contains("d3d12=n,b;d3d12core=n,b"))
        XCTAssertEqual(e["GLUON_RESOLVED"], "wined3d,dxvk,vkd3d")
        // a user WINEDLLOVERRIDES is kept (appended), and one that names winedbg passes through unchanged
        e = envFor(["WINEDLLOVERRIDES": "winedbg.exe=d;foo=n"])
        XCTAssertTrue(e["WINEDLLOVERRIDES"]!.hasSuffix(";winedbg.exe=d;foo=n"))
        XCTAssertEqual(e["WINEDLLOVERRIDES"]!.components(separatedBy: "winedbg").count, 2, "Gluon adds no winedbg entry")
    }

    func testNoQuirksForUnlistedApps() {
        let r = build(["SteamAppId": "424242"])
        XCTAssertEqual(r.backends, Backends(d3d9: .wined3d, d3d11: .dxmt, d3d12: r.backends.d3d12))
        XCTAssertNil(Quirks.replaceExe(env: ["SteamAppId": "424242"], args: ["/g/REDprelauncher.exe"], ops: quietOps()))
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
        write(FileSystem.join(lib, OverlayLibrary.shim))
        write(FileSystem.join(lib, OverlayLibrary.glFix))
        XCTAssertNil(envFor([:])["GLUON_OVERLAY_SHIM"])
        var e = envFor(["STEAM_DYLD_INSERT_LIBRARIES": "/steam/overlay.dylib"])
        XCTAssertEqual(e["GLUON_OVERLAY_SHIM"], FileSystem.join(lib, OverlayLibrary.shim))
        XCTAssertEqual(e["STEAM_DYLD_INSERT_LIBRARIES"],
                       "/steam/overlay.dylib:" + FileSystem.join(lib, OverlayLibrary.glFix))
        e = envFor(["STEAM_DYLD_INSERT_LIBRARIES": "/steam/overlay.dylib", "GLUON_NO_OVERLAY_SHIM": "1",
                    "GLUON_OVERLAY_GLFIX": "0"])
        XCTAssertNil(e["GLUON_OVERLAY_SHIM"])
        XCTAssertEqual(e["STEAM_DYLD_INSERT_LIBRARIES"], "/steam/overlay.dylib")
    }

    private func writeOverlayLoader() -> String {
        let loader = FileSystem.join(tmp, "rt/lib", OverlayLibrary.loader)
        write(loader)
        return loader
    }

    func testOverlayLoaderIsOfferedToTheGameWhenSteamPassesOverlayLibraries() {
        let loader = writeOverlayLoader()
        XCTAssertEqual(envFor(["STEAM_DYLD_INSERT_LIBRARIES": "/steam/overlay.dylib"])["GLUON_GAME_DYLD_INSERT_LIBRARIES"],
                       loader)
    }

    func testOverlayLoaderIsOfferedWithOrWithoutSteamworks() {
        let loader = writeOverlayLoader()
        let e = envFor(["STEAM_DYLD_INSERT_LIBRARIES": "/steam/overlay.dylib", "SteamAppId": "12120"])
        XCTAssertEqual(e["GLUON_GAME_DYLD_INSERT_LIBRARIES"], loader)
    }

    func testOverlayLoaderIsNotOfferedWithoutOverlayLibraries() {
        _ = writeOverlayLoader()
        XCTAssertNil(envFor([:])["GLUON_GAME_DYLD_INSERT_LIBRARIES"])
    }

    func testOverlayLoaderMissingFromTheRuntimeLeavesTheGameAlone() {
        XCTAssertNil(envFor(["STEAM_DYLD_INSERT_LIBRARIES": "/steam/overlay.dylib"])["GLUON_GAME_DYLD_INSERT_LIBRARIES"])
    }

    func testWineDropsInheritedDyldInsertionAndKeepsTheOverlayVariables() {
        let loader = writeOverlayLoader()
        for variant in WineVariant.allCases {
            let env = envFor(["DYLD_INSERT_LIBRARIES": "/steam/steamloader.dylib",
                              "STEAM_DYLD_INSERT_LIBRARIES": "/steam/overlay.dylib"], variant: variant)
            XCTAssertNil(env["DYLD_INSERT_LIBRARIES"], "\(variant)")
            XCTAssertEqual(env["STEAM_DYLD_INSERT_LIBRARIES"], "/steam/overlay.dylib")
            XCTAssertEqual(env["GLUON_GAME_DYLD_INSERT_LIBRARIES"], loader)
        }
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

    func testTheDxmtShaderCacheIsKeptPerVariantAndApp() {
        let caches = FileSystem.join(tmp, "home/Library/Caches/gluon/dxmt")
        XCTAssertEqual(envFor([:])["DXMT_SHADER_CACHE_PATH"], FileSystem.join(caches, "cx/845070"))
        XCTAssertEqual(envFor([:], variant: .arm64)["DXMT_SHADER_CACHE_PATH"], FileSystem.join(caches, "arm64/845070"))
        XCTAssertEqual(envFor(["DXMT_SHADER_CACHE_PATH": "/c"])["DXMT_SHADER_CACHE_PATH"], "/c")
    }

    func testGStreamerLoadsOnlyTheShippedPluginsAndKeepsItsRegistryInTheCompatData() {
        let plugins = FileSystem.join(tmp, "rt/lib/gstreamer-1.0")
        mkdir(plugins)
        let compat = FileSystem.join(tmp, "cd")
        // a host GStreamer installation is never searched, and the registry does not go to ~/.cache
        let host = "/opt/homebrew/lib/gstreamer-1.0"
        let e = envFor(["STEAM_COMPAT_DATA_PATH": compat, "GST_PLUGIN_SYSTEM_PATH_1_0": host])
        XCTAssertEqual(e["GST_PLUGIN_SYSTEM_PATH_1_0"], plugins)
        XCTAssertEqual(e["GST_REGISTRY_1_0"], FileSystem.join(compat, "gstreamer-1.0", "registry.cx.bin"))
        let arm64 = envFor(["STEAM_COMPAT_DATA_PATH": compat], variant: .arm64)
        XCTAssertEqual(arm64["GST_REGISTRY_1_0"], FileSystem.join(compat, "gstreamer-1.0", "registry.arm64.bin"))
    }

    func testGStreamerRegistryFallsBackToTheCacheOutsideSteam() {
        mkdir(FileSystem.join(tmp, "rt/lib/gstreamer-1.0"))
        XCTAssertEqual(envFor([:])["GST_REGISTRY_1_0"],
                       FileSystem.join(tmp, "home/Library/Caches/gluon/gstreamer-1.0/registry.cx.bin"))
    }

    func testGStreamerIsLeftAloneWhenTheRuntimeHasNoPlugins() {
        let e = envFor(["GST_PLUGIN_SYSTEM_PATH_1_0": "/x"])
        XCTAssertEqual(e["GST_PLUGIN_SYSTEM_PATH_1_0"], "/x")
        XCTAssertNil(e["GST_REGISTRY_1_0"])
    }
}
