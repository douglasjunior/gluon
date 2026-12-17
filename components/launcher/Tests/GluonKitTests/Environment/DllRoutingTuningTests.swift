import XCTest
@testable import GluonKit

final class DllRoutingTuningTests: XCTestCase {
    func testDxmtAndD3DMetalRouting() {
        let dxmt = DllRouting.make(backends: Backends(d3d9: .wined3d, d3d11: .dxmt, d3d12: .wined3d),
                                   lib: "/L", gptk: "/G")
        XCTAssertEqual(dxmt.dllPath, ["/L/dxmt"])
        XCTAssertEqual(dxmt.overrides, ["d3d11=b", "d3d10core=b", "dxgi=b", "winemetal=b", "d3d9=b"])
        let metal = DllRouting.make(backends: Backends(d3d9: .dxvk, d3d11: .d3dmetal, d3d12: .d3dmetal),
                                    lib: "/L", gptk: "/G")
        XCTAssertEqual(metal.dllPath, ["/G/wine", "/L/dxmt"])
        XCTAssertEqual(metal.overrides,
                       ["d3d11=b", "dxgi=b", "d3d10core=b", "winemetal=b", "d3d9=n,b", "d3d12=b", "d3d12core=b"])
    }

    func testD3DMetalD3D11RoutingFallsBackToDxmtForTheArchitectureTheGPTKLacks() {
        let routing = DllRouting.make(backends: Backends(d3d9: .wined3d, d3d11: .d3dmetal, d3d12: .vkd3d),
                                      lib: "/L", gptk: "/G")
        // the GPTK is searched first: 64-bit processes find their DLLs there, 32-bit ones fall through to DXMT
        XCTAssertEqual(routing.dllPath, ["/G/wine", "/L/dxmt"])
        XCTAssertEqual(routing.overrides,
                       ["d3d11=b", "dxgi=b", "d3d10core=b", "winemetal=b", "d3d9=b", "d3d12=n,b", "d3d12core=n,b"])
    }

    func testDllPathHasNoDuplicateEntries() {
        let routing = DllRouting.make(backends: Backends(d3d9: .wined3d, d3d11: .d3dmetal, d3d12: .d3dmetal),
                                      lib: "/L", gptk: "/G")
        XCTAssertEqual(routing.dllPath, ["/G/wine", "/L/dxmt"])
        let d3d12Only = DllRouting.make(backends: Backends(d3d9: .wined3d, d3d11: .dxmt, d3d12: .d3dmetal),
                                        lib: "/L", gptk: "/G")
        XCTAssertEqual(d3d12Only.dllPath, ["/L/dxmt", "/G/wine"])
    }

    func testDxvkAndVkd3dRouting() {
        let routing = DllRouting.make(backends: Backends(d3d9: .wined3d, d3d11: .dxvk, d3d12: .vkd3d),
                                      lib: "/L", gptk: "/G")
        XCTAssertEqual(routing.dllPath, ["/L/wined3d"])
        XCTAssertEqual(routing.overrides,
                       ["d3d11=n,b", "d3d10core=n,b", "dxgi=n,b", "d3d9=b", "d3d12=n,b", "d3d12core=n,b"])
    }

    func testLoggingDefaultsFollowGluonLogAndNeverOverrideWinedebug() {
        func debug(_ env: [String: String]) -> String? {
            var e = env
            Tuning.applyLogging(to: &e)
            return e["WINEDEBUG"]
        }
        XCTAssertEqual(debug([:]), "-all")
        XCTAssertEqual(debug(["GLUON_LOG": "1"]), "err+all")
        XCTAssertEqual(debug(["GLUON_LOG": "2"]), "err+all,fixme+all")
        XCTAssertEqual(debug(["GLUON_LOG": "2", "WINEDEBUG": "+loaddll"]), "+loaddll")
    }

    func testTheArm64VariantKeepsFexsOwnEflagsUnlessExported() {
        func tuned(_ variant: WineVariant, _ env: [String: String] = [:]) -> String? {
            var e = env
            Tuning.applyDefaults(variant: variant, to: &e)
            return e["LMISXH_AKMOCL_EFLAGS"]
        }
        XCTAssertEqual(tuned(.arm64), "0")
        XCTAssertEqual(tuned(.arm64, ["LMISXH_AKMOCL_EFLAGS": "1"]), "1")
        XCTAssertNil(tuned(.cx))
    }

    func testMsyncOnlyOnTheCodeWeaversBase() {
        func tuned(_ variant: WineVariant, _ env: [String: String] = [:]) -> [String: String] {
            var e = env
            Tuning.applyDefaults(variant: variant, to: &e)
            return e
        }
        XCTAssertEqual(tuned(.cx)["WINEMSYNC"], "1")
        XCTAssertEqual(tuned(.cx)["DXMT_LOG_LEVEL"], "error")
        XCTAssertNil(tuned(.arm64)["WINEMSYNC"])
        XCTAssertNil(tuned(.cx, ["GLUON_MSYNC": "0"])["WINEMSYNC"])
        XCTAssertEqual(tuned(.cx, ["WINEMSYNC": "0"])["WINEMSYNC"], "0")
        XCTAssertEqual(tuned(.cx, ["DXMT_LOG_LEVEL": "info"])["DXMT_LOG_LEVEL"], "info")
    }

    func testSettingsAreOnlyDefaults() {
        var env = ["GLUON_MSYNC": "1"]
        var settings = GluonSettings()
        settings.overlayShim = false; settings.msync = false; settings.verboseLogging = true
        settings.performanceHud = true
        settings.applyDefaults(to: &env)
        XCTAssertEqual(env, ["GLUON_MSYNC": "1", "GLUON_NO_OVERLAY_SHIM": "1", "GLUON_LOG": "1", "MTL_HUD_ENABLED": "1"])
        var untouched: [String: String] = [:]
        GluonSettings().applyDefaults(to: &untouched)
        XCTAssertTrue(untouched.isEmpty)
    }

    func testTheDefaultVariantIsReadAndAnUnknownOneIgnored() {
        let support = makeTemp()
        defer { try? FileManager.default.removeItem(atPath: support) }
        XCTAssertNil(GluonSettings.load(appSupport: support).defaultVariant)
        write(FileSystem.join(support, "settings.json"), #"{"defaultVariant": "arm64", "msync": false}"#)
        XCTAssertEqual(GluonSettings.load(appSupport: support).defaultVariant, .arm64)
        write(FileSystem.join(support, "settings.json"), #"{"defaultVariant": "upstream", "msync": false}"#)
        let settings = GluonSettings.load(appSupport: support)
        XCTAssertNil(settings.defaultVariant)
        XCTAssertFalse(settings.msync, "an unknown variant leaves the other settings alone")
    }
}
