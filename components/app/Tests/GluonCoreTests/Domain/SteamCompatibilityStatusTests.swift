import Foundation
import XCTest
@testable import GluonCore

final class SteamCompatibilityStatusTests: XCTestCase {
    func testParseLatestSteamStartResetsEnablerFeaturesAndHelperDoesNot() {
        let jsonl = """
        {"source":"enabler","event":"start","process":"steam_osx","reference_build":"1794536281","tested":true,"time":"2026-12-06T00:00:00Z"}
        {"source":"enabler","event":"feature","feature":"compat_enable","state":"failed","reference_build":"1794536281","tested":true,"detail":"old failure","time":"2026-12-06T00:00:00Z"}
        {"source":"lsteamclient","event":"missing_interface","interface":"SteamOld001","appid":"292030","time":"2026-12-06T00:05:00Z"}
        {"source":"enabler","event":"start","process":"steam_osx","reference_build":"1794536281","tested":true,"time":"2026-12-06T01:00:00Z"}
        {"source":"enabler","event":"feature","feature":"compat_enable","state":"ok","reference_build":"1794536281","tested":true,"detail":"hooked","time":"2026-12-06T01:00:00Z"}
        {"source":"enabler","event":"start","process":"steam_helper","reference_build":"1794536281","tested":true,"time":"2026-12-06T01:00:01Z"}
        {"source":"enabler","event":"feature","feature":"webpatch","state":"ok","reference_build":"1794536281","tested":true,"detail":"hooks installed","time":"2026-12-06T01:00:01Z"}
        not-json-at-all
        {"source":"lsteamclient","event":"missing_interface","interface":"SteamUtils099","appid":"424840","time":"2026-12-06T01:05:00Z"}
        {"source":"lsteamclient","event":"missing_interface","interface":"SteamUtils099","appid":"424840","time":"2026-12-06T01:06:00Z"}
        """
        let status = SteamCompatibilityStatus.parse(jsonl)
        XCTAssertEqual(status.steamBuild, .tested("1794536281"))
        XCTAssertTrue(status.failedFeatures.isEmpty)
        XCTAssertEqual(status.features[.compatEnable]?.state, .ok)
        XCTAssertEqual(status.features[.webpatch]?.state, .ok)
        XCTAssertEqual(status.missingInterfaces, [MissingInterfaceReport(appID: "424840", interfaceName: "SteamUtils099")])
    }

    func testFailedNativeBuildCheckReachesTheNoticeAsItsOwnFeature() {
        let jsonl = """
        {"source":"enabler","event":"start","process":"steam_osx","reference_build":"1000000000","tested":true}
        {"source":"enabler","event":"feature","feature":"native_build_check","state":"failed","reference_build":"1000000000","tested":true,"detail":"build check not found"}
        """
        let status = SteamCompatibilityStatus.parse(jsonl)
        XCTAssertEqual(status.features[.nativeBuildCheck]?.state, .failed)
        XCTAssertEqual(
            SteamCompatibilityNotice.make(status: status, games: [])?.failedFeatures,
            [.nativeBuildCheck]
        )
    }

    func testPendingIsNotFailureAndHelperRestartResetsWebpatchToPending() {
        let startingJsonl = """
        {"source":"enabler","event":"start","process":"steam_osx","reference_build":"1794536281","tested":true}
        {"source":"enabler","event":"start","process":"steam_helper","reference_build":"1794536281","tested":true}
        {"source":"enabler","event":"feature","feature":"webpatch","state":"pending","reference_build":"1794536281","tested":true,"detail":"awaiting steamui scripts"}
        """
        let starting = SteamCompatibilityStatus.parse(startingJsonl)
        XCTAssertEqual(starting.features[.webpatch]?.state, .pending)
        XCTAssertTrue(starting.failedFeatures.isEmpty)
        XCTAssertNil(SteamCompatibilityNotice.make(status: starting, games: []))

        let helperRestartJsonl = """
        {"source":"enabler","event":"start","process":"steam_osx","reference_build":"1794536281","tested":true}
        {"source":"enabler","event":"feature","feature":"compat_enable","state":"ok","reference_build":"1794536281","tested":true,"detail":"hooked"}
        {"source":"enabler","event":"feature","feature":"webpatch","state":"ok","reference_build":"1794536281","tested":true,"detail":"all steamui anchors patched"}
        {"source":"enabler","event":"start","process":"steam_helper","reference_build":"1794536281","tested":true}
        {"source":"enabler","event":"feature","feature":"webpatch","state":"pending","reference_build":"1794536281","tested":true,"detail":"awaiting steamui scripts"}
        """
        let restarted = SteamCompatibilityStatus.parse(helperRestartJsonl)
        XCTAssertEqual(restarted.features[.compatEnable]?.state, .ok)
        XCTAssertEqual(restarted.features[.webpatch]?.state, .pending)
        XCTAssertNil(SteamCompatibilityNotice.make(status: restarted, games: []))

        let failedJsonl = helperRestartJsonl + "\n" +
        #"{"source":"enabler","event":"feature","feature":"webpatch","state":"failed","reference_build":"1794536281","tested":true,"detail":"required steamui anchors not found"}"#
        let failed = SteamCompatibilityStatus.parse(failedJsonl)
        XCTAssertEqual(failed.features[.webpatch]?.state, .failed)
        XCTAssertEqual(SteamCompatibilityNotice.make(status: failed, games: [])?.failedFeatures, [.webpatch])
    }

    func testWebpatchAllOutcomesIncludingFullSessionPendingFromCache() {
        let cachedSessionJsonl = """
        {"source":"enabler","event":"start","process":"steam_osx","reference_build":"1794536281","tested":true}
        {"source":"enabler","event":"feature","feature":"compat_enable","state":"ok","reference_build":"1794536281","tested":true,"detail":"hooked"}
        {"source":"enabler","event":"feature","feature":"oslist_override","state":"ok","reference_build":"1794536281","tested":true,"detail":"hooked"}
        {"source":"enabler","event":"feature","feature":"compat_webui","state":"ok","reference_build":"1794536281","tested":true,"detail":"hooked"}
        {"source":"enabler","event":"feature","feature":"spawn_filter","state":"ok","reference_build":"1794536281","tested":true,"detail":"hooked"}
        {"source":"enabler","event":"feature","feature":"terminate_fallback","state":"ok","reference_build":"1794536281","tested":true,"detail":"hooked"}
        {"source":"enabler","event":"start","process":"steam_helper","reference_build":"1794536281","tested":true}
        {"source":"enabler","event":"feature","feature":"webpatch","state":"pending","reference_build":"1794536281","tested":true,"detail":"awaiting steamui scripts"}
        """
        let cached = SteamCompatibilityStatus.parse(cachedSessionJsonl)
        XCTAssertEqual(cached.features[.webpatch]?.state, .pending)
        XCTAssertTrue(cached.failedFeatures.isEmpty)
        XCTAssertNil(SteamCompatibilityNotice.make(status: cached, games: []))

        let skipped = SteamCompatibilityStatus.parse(
            cachedSessionJsonl + "\n" +
            #"{"source":"enabler","event":"feature","feature":"webpatch","state":"skipped","reference_build":"1794536281","tested":true,"detail":"disabled"}"#
        )
        XCTAssertEqual(skipped.features[.webpatch]?.state, .skipped)
        XCTAssertNil(SteamCompatibilityNotice.make(status: skipped, games: []))

        let ok = SteamCompatibilityStatus.parse(
            cachedSessionJsonl + "\n" +
            #"{"source":"enabler","event":"feature","feature":"webpatch","state":"ok","reference_build":"1794536281","tested":true,"detail":"all steamui anchors patched"}"#
        )
        XCTAssertEqual(ok.features[.webpatch]?.state, .ok)
        XCTAssertNil(SteamCompatibilityNotice.make(status: ok, games: []))
    }

    func testOkOverridesFailedAndSkippedIsIgnoredInNotice() {
        let jsonl = """
        {"source":"enabler","event":"feature","feature":"webpatch","state":"failed","reference_build":"1794536281","tested":true,"detail":"miss"}
        {"source":"enabler","event":"feature","feature":"webpatch","state":"ok","reference_build":"1794536281","tested":true,"detail":"patched"}
        {"source":"enabler","event":"feature","feature":"spawn_filter","state":"skipped","reference_build":"1794536281","tested":true,"detail":"disabled"}
        """
        let status = SteamCompatibilityStatus.parse(jsonl)
        XCTAssertEqual(status.features[.webpatch]?.state, .ok)
        XCTAssertEqual(status.features[.spawnFilter]?.state, .skipped)
        XCTAssertNil(SteamCompatibilityNotice.make(status: status, games: []))
    }

    func testMissingFileIsEmptyAndALineWithoutAReferenceKeepsTheBuild() {
        let missing = SteamStatusReader.load(from: URL(fileURLWithPath: "/nonexistent/steam-status.jsonl"))
        XCTAssertEqual(missing, SteamCompatibilityStatus())

        let jsonl = """
        {"source":"enabler","event":"start","process":"steam_osx","reference_build":"1000000000","tested":false}
        {"source":"enabler","event":"start","process":"steam_helper","reference_build":"","tested":false}
        """
        XCTAssertEqual(SteamCompatibilityStatus.parse(jsonl).steamBuild, .untested(reference: "1000000000"))

        let noReference = SteamCompatibilityStatus.parse(
            #"{"source":"enabler","event":"start","process":"steam_osx","reference_build":"","tested":false}"#
        )
        XCTAssertNil(noReference.steamBuild)
    }

    func testTheNewestLineSaysWhichBuildIsRunning() {
        let jsonl = """
        {"source":"enabler","event":"start","process":"steam_osx","reference_build":"1000000000","tested":true}
        {"source":"enabler","event":"feature","feature":"compat_enable","state":"ok","reference_build":"1000000000","tested":false}
        """
        XCTAssertEqual(SteamCompatibilityStatus.parse(jsonl).steamBuild, .untested(reference: "1000000000"))

        let restarted = jsonl + "\n" +
            #"{"source":"enabler","event":"start","process":"steam_osx","reference_build":"","tested":false}"#
        XCTAssertNil(SteamCompatibilityStatus.parse(restarted).steamBuild)
    }

    func testABinaryTheEnablerCouldNotIdentifyIsNotReportedAsNewer() {
        let jsonl = """
        {"source":"enabler","event":"start","process":"steam_osx","reference_build":"1000000000","tested":false}
        {"source":"enabler","event":"feature","feature":"compat_enable","state":"failed","reference_build":"1000000000","tested":null}
        """
        XCTAssertEqual(SteamCompatibilityStatus.parse(jsonl).steamBuild, .unidentified)
    }

    func testAnUntestedBuildWhereEverythingWorksHasNoNotice() {
        let status = SteamCompatibilityStatus.parse("""
        {"source":"enabler","event":"start","process":"steam_osx","reference_build":"1000000000","tested":false}
        {"source":"enabler","event":"feature","feature":"compat_enable","state":"ok","reference_build":"1000000000","tested":false}
        """)
        XCTAssertNil(SteamCompatibilityNotice.make(status: status, games: []))
    }

    func testFailedFeaturesSortedAndMissingGameRefsMapped() {
        let games = [GameEntry(id: "424840", name: "Little Nightmares", lastPlayed: nil, sizeOnDisk: nil,
                               isDefault: true)]
        let status = SteamCompatibilityStatus(
            steamBuild: .untested(reference: "1000000000"),
            features: [
                .terminateFallback: EnablerFeatureStatus(
                    feature: .terminateFallback, state: .failed, detail: "anchor not found"),
                .compatEnable: EnablerFeatureStatus(
                    feature: .compatEnable, state: .failed, detail: "anchor not found"),
            ],
            missingInterfaces: [
                MissingInterfaceReport(appID: "424840", interfaceName: "SteamUtils099"),
                MissingInterfaceReport(appID: "999999", interfaceName: "SteamInput010"),
                MissingInterfaceReport(appID: nil, interfaceName: "SteamUser023"),
            ]
        )
        let notice = SteamCompatibilityNotice.make(status: status, games: games)
        XCTAssertEqual(notice?.failedFeatures, [.compatEnable, .terminateFallback])
        XCTAssertEqual(notice?.steamBuild, .untested(reference: "1000000000"))
        XCTAssertEqual(notice?.missingInterfaces, [
            .init(game: .named("Little Nightmares"), interfaceName: "SteamUtils099"),
            .init(game: .appID("999999"), interfaceName: "SteamInput010"),
            .init(game: .unknown, interfaceName: "SteamUser023"),
        ])
    }

    func testCompatibilityNoticePtBRLocalizationsPresentAndAccurate() throws {
        let dict = try portugueseStrings()

        let keys = [
            "Your Steam is newer than the versions this Gluon knows (last tested build: %@). Gluon needs to be updated.",
            "Steam build %@ is supported by this version of Gluon, but a compatibility check failed. Restart Steam or check the logs for details.",
            "Installed Steam build could not be identified. Restart Steam or check the logs for details.",
        ]
        for key in keys {
            let value = dict[key]
            XCTAssertNotNil(value, "Missing pt-BR translation for: \(key)")
            XCTAssertFalse(value?.isEmpty ?? true)
        }
        let testedPt = dict[keys[1]] ?? ""
        XCTAssertFalse(testedPt.contains("atualizar o Gluon"))
        let unknownPt = dict[keys[2]] ?? ""
        XCTAssertFalse(unknownPt.contains("atualizar o Gluon"))
    }
}
