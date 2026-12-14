import XCTest
import GluonKit
@testable import GluonCore

final class RuntimeOfferTests: XCTestCase {
    private func waiting(_ reason: RuntimeRequest.Reason?, variant: WineVariant = .cx) -> GameState {
        var state = GameState()
        state.exe = "/Steam/steamapps/common/Hogwarts/Phoenix.exe"
        state.pendingRuntime = reason.map { RuntimeRequest(variant: variant, reason: $0) }
        return state
    }

    func testAGameThatNeedsD3D12AndWaitsForARuntimeIsOfferedIt() {
        let offer = RuntimeOffer.make(appId: "990080", state: waiting(.needsD3D12), steamName: "Hogwarts Legacy")
        XCTAssertEqual(offer, RuntimeOffer(id: "990080", gameName: "Hogwarts Legacy", variant: .cx))
    }

    func testARuntimeThatWasSimplyChosenIsNoOfferAndNothingWaitingIsNone() {
        XCTAssertNil(RuntimeOffer.make(appId: "1", state: waiting(.variantChosen), steamName: "G"))
        XCTAssertNil(RuntimeOffer.make(appId: "1", state: waiting(nil), steamName: "G"))
    }

    func testTheGameIsNamedByItsExecutableWhenSteamHasNoName() {
        XCTAssertEqual(RuntimeOffer.make(appId: "1", state: waiting(.needsD3D12), steamName: nil)?.gameName, "Phoenix")
    }

    func testEachKindOfOfferHasItsOwnKeyForTheSameGame() {
        let runtime = GameOffer.runtime(RuntimeOffer(id: "7", gameName: "G", variant: .cx))
        let suggestion = GameOffer.suggestion(RunSuggestionOffer(id: "7", gameName: "G", suggestion: .variant(.arm64)))
        XCTAssertNotEqual(runtime.key, suggestion.key)
        XCTAssertEqual([runtime.appId, suggestion.appId], ["7", "7"])
    }
}

final class RosettaGateTests: XCTestCase {
    private final class Calls {
        var probes = 0
        var installs = 0
    }

    private func ensure(for variant: WineVariant, installedAtFirst: Bool, installWorks: Bool = true) async
        -> (ok: Bool, calls: Calls) {
        let calls = Calls()
        var installed = installedAtFirst
        let ok = await Rosetta.ensureInstalled(
            for: variant,
            isInstalled: { calls.probes += 1; return installed },
            install: { calls.installs += 1; installed = installWorks; return installWorks })
        return (ok, calls)
    }

    func testARuntimeThatRunsUnderRosettaNeedsRosettaFirst() async {
        let missing = await ensure(for: .cx, installedAtFirst: false)
        XCTAssertTrue(missing.ok)
        XCTAssertEqual(missing.calls.installs, 1, "the installer macOS asks consent for runs")
        let present = await ensure(for: .cx, installedAtFirst: true)
        XCTAssertTrue(present.ok)
        XCTAssertEqual(present.calls.installs, 0)
    }

    func testARuntimeThatIsNotInstalledWhenTheUserDeclinesStopsTheDownload() async {
        let declined = await ensure(for: .cx, installedAtFirst: false, installWorks: false)
        XCTAssertFalse(declined.ok)
    }

    func testANativeRuntimeNeverAsksForRosetta() async {
        let result = await ensure(for: .arm64, installedAtFirst: false)
        XCTAssertTrue(result.ok)
        XCTAssertEqual(result.calls.probes + result.calls.installs, 0)
    }
}
