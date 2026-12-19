import Foundation
import XCTest
@testable import GluonCore

final class SteamCompatibilityStatusTests: XCTestCase {
    func testParseLatestSteamStartResetsEnablerFeaturesAndHelperDoesNot() {
        let jsonl = """
        {"source":"enabler","event":"start","process":"steam_osx","steam_build":"1794536281","time":"2026-12-06T00:00:00Z"}
        {"source":"enabler","event":"feature","feature":"compat_enable","state":"failed","steam_build":"1794536281","detail":"old failure","time":"2026-12-06T00:00:00Z"}
        {"source":"lsteamclient","event":"missing_interface","interface":"SteamOld001","appid":"292030","time":"2026-12-06T00:05:00Z"}
        {"source":"enabler","event":"start","process":"steam_osx","steam_build":"1794536281","time":"2026-12-06T01:00:00Z"}
        {"source":"enabler","event":"feature","feature":"compat_enable","state":"ok","steam_build":"1794536281","detail":"hooked","time":"2026-12-06T01:00:00Z"}
        {"source":"enabler","event":"start","process":"steam_helper","steam_build":"1794536281","time":"2026-12-06T01:00:01Z"}
        {"source":"enabler","event":"feature","feature":"webpatch","state":"ok","steam_build":"1794536281","detail":"hooks installed","time":"2026-12-06T01:00:01Z"}
        not-json-at-all
        {"source":"lsteamclient","event":"missing_interface","interface":"SteamUtils099","appid":"424840","time":"2026-12-06T01:05:00Z"}
        {"source":"lsteamclient","event":"missing_interface","interface":"SteamUtils099","appid":"424840","time":"2026-12-06T01:06:00Z"}
        """
        let status = SteamCompatibilityStatus.parse(jsonl)
        XCTAssertEqual(status.steamBuild, "1794536281")
        XCTAssertTrue(status.failedFeatures.isEmpty)
        XCTAssertEqual(status.features[.compatEnable]?.state, .ok)
        XCTAssertEqual(status.features[.webpatch]?.state, .ok)
        XCTAssertEqual(status.missingInterfaces, [MissingInterfaceReport(appID: "424840", interfaceName: "SteamUtils099")])
    }

    func testFailedNativeBuildCheckReachesTheNoticeAsItsOwnFeature() {
        let jsonl = """
        {"source":"enabler","event":"start","process":"steam_osx","steam_build":"1797451042"}
        {"source":"enabler","event":"feature","feature":"native_build_check","state":"failed","steam_build":"1797451042","detail":"build check not found"}
        """
        let status = SteamCompatibilityStatus.parse(jsonl)
        XCTAssertEqual(status.features[.nativeBuildCheck]?.state, .failed)
        XCTAssertEqual(
            SteamCompatibilityNotice.make(status: status, games: [], validatedBuild: "1797451042")?.failedFeatures,
            [.nativeBuildCheck]
        )
    }

    func testPendingIsNotFailureAndHelperRestartResetsWebpatchToPending() {
        let startingJsonl = """
        {"source":"enabler","event":"start","process":"steam_osx","steam_build":"1794536281"}
        {"source":"enabler","event":"start","process":"steam_helper","steam_build":"1794536281"}
        {"source":"enabler","event":"feature","feature":"webpatch","state":"pending","steam_build":"1794536281","detail":"awaiting steamui scripts"}
        """
        let starting = SteamCompatibilityStatus.parse(startingJsonl)
        XCTAssertEqual(starting.features[.webpatch]?.state, .pending)
        XCTAssertTrue(starting.failedFeatures.isEmpty)
        XCTAssertNil(SteamCompatibilityNotice.make(status: starting, games: [], validatedBuild: "1794536281"))

        let helperRestartJsonl = """
        {"source":"enabler","event":"start","process":"steam_osx","steam_build":"1794536281"}
        {"source":"enabler","event":"feature","feature":"compat_enable","state":"ok","steam_build":"1794536281","detail":"hooked"}
        {"source":"enabler","event":"feature","feature":"webpatch","state":"ok","steam_build":"1794536281","detail":"all steamui anchors patched"}
        {"source":"enabler","event":"start","process":"steam_helper","steam_build":"1794536281"}
        {"source":"enabler","event":"feature","feature":"webpatch","state":"pending","steam_build":"1794536281","detail":"awaiting steamui scripts"}
        """
        let restarted = SteamCompatibilityStatus.parse(helperRestartJsonl)
        XCTAssertEqual(restarted.features[.compatEnable]?.state, .ok)
        XCTAssertEqual(restarted.features[.webpatch]?.state, .pending)
        XCTAssertNil(SteamCompatibilityNotice.make(status: restarted, games: [], validatedBuild: "1794536281"))

        let failedJsonl = helperRestartJsonl + "\n" +
        #"{"source":"enabler","event":"feature","feature":"webpatch","state":"failed","steam_build":"1794536281","detail":"required steamui anchors not found"}"#
        let failed = SteamCompatibilityStatus.parse(failedJsonl)
        XCTAssertEqual(failed.features[.webpatch]?.state, .failed)
        XCTAssertEqual(SteamCompatibilityNotice.make(status: failed, games: [], validatedBuild: "1794536281")?.failedFeatures, [.webpatch])
    }

    func testWebpatchAllOutcomesIncludingFullSessionPendingFromCache() {
        let cachedSessionJsonl = """
        {"source":"enabler","event":"start","process":"steam_osx","steam_build":"1794536281"}
        {"source":"enabler","event":"feature","feature":"compat_enable","state":"ok","steam_build":"1794536281","detail":"hooked"}
        {"source":"enabler","event":"feature","feature":"oslist_override","state":"ok","steam_build":"1794536281","detail":"hooked"}
        {"source":"enabler","event":"feature","feature":"compat_webui","state":"ok","steam_build":"1794536281","detail":"hooked"}
        {"source":"enabler","event":"feature","feature":"spawn_filter","state":"ok","steam_build":"1794536281","detail":"hooked"}
        {"source":"enabler","event":"feature","feature":"terminate_fallback","state":"ok","steam_build":"1794536281","detail":"hooked"}
        {"source":"enabler","event":"start","process":"steam_helper","steam_build":"1794536281"}
        {"source":"enabler","event":"feature","feature":"webpatch","state":"pending","steam_build":"1794536281","detail":"awaiting steamui scripts"}
        """
        let cached = SteamCompatibilityStatus.parse(cachedSessionJsonl)
        XCTAssertEqual(cached.features[.webpatch]?.state, .pending)
        XCTAssertTrue(cached.failedFeatures.isEmpty)
        XCTAssertNil(SteamCompatibilityNotice.make(status: cached, games: [], validatedBuild: "1794536281"))

        let skipped = SteamCompatibilityStatus.parse(
            cachedSessionJsonl + "\n" +
            #"{"source":"enabler","event":"feature","feature":"webpatch","state":"skipped","steam_build":"1794536281","detail":"disabled"}"#
        )
        XCTAssertEqual(skipped.features[.webpatch]?.state, .skipped)
        XCTAssertNil(SteamCompatibilityNotice.make(status: skipped, games: [], validatedBuild: "1794536281"))

        let ok = SteamCompatibilityStatus.parse(
            cachedSessionJsonl + "\n" +
            #"{"source":"enabler","event":"feature","feature":"webpatch","state":"ok","steam_build":"1794536281","detail":"all steamui anchors patched"}"#
        )
        XCTAssertEqual(ok.features[.webpatch]?.state, .ok)
        XCTAssertNil(SteamCompatibilityNotice.make(status: ok, games: [], validatedBuild: "1794536281"))
    }

    func testOkOverridesFailedAndSkippedIsIgnoredInNotice() {
        let jsonl = """
        {"source":"enabler","event":"feature","feature":"webpatch","state":"failed","steam_build":"1794536281","detail":"miss"}
        {"source":"enabler","event":"feature","feature":"webpatch","state":"ok","steam_build":"1794536281","detail":"patched"}
        {"source":"enabler","event":"feature","feature":"spawn_filter","state":"skipped","steam_build":"1794536281","detail":"disabled"}
        """
        let status = SteamCompatibilityStatus.parse(jsonl)
        XCTAssertEqual(status.features[.webpatch]?.state, .ok)
        XCTAssertEqual(status.features[.spawnFilter]?.state, .skipped)
        XCTAssertNil(SteamCompatibilityNotice.make(status: status, games: []))
    }

    func testUnknownBuildDoesNotOverwriteKnownAndMissingFileIsEmpty() {
        let missing = SteamStatusReader.load(from: URL(fileURLWithPath: "/nonexistent/steam-status.jsonl"))
        XCTAssertEqual(missing, SteamCompatibilityStatus())

        let jsonl = """
        {"source":"enabler","event":"start","process":"steam_osx","steam_build":"1794536281"}
        {"source":"enabler","event":"start","process":"steam_helper","steam_build":"unknown"}
        """
        let status = SteamCompatibilityStatus.parse(jsonl)
        XCTAssertEqual(status.steamBuild, "1794536281")

        let onlyUnknown = SteamCompatibilityStatus.parse("{\"source\":\"enabler\",\"event\":\"start\",\"steam_build\":\"unknown\"}")
        XCTAssertNil(onlyUnknown.steamBuild)
    }

    func testFailedFeaturesSortedAndMissingGameRefsMapped() {
        let games = [GameEntry(id: "424840", name: "Little Nightmares", lastPlayed: nil, sizeOnDisk: nil,
                               isDefault: true)]
        let status = SteamCompatibilityStatus(
            steamBuild: "1800000000",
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
        let notice = SteamCompatibilityNotice.make(status: status, games: games, validatedBuild: "1794536281")
        XCTAssertEqual(notice?.failedFeatures, [.compatEnable, .terminateFallback])
        XCTAssertEqual(notice?.cause, .unvalidatedSteamBuild(installed: "1800000000", validated: "1794536281"))
        XCTAssertEqual(notice?.missingInterfaces, [
            .init(game: .named("Little Nightmares"), interfaceName: "SteamUtils099"),
            .init(game: .appID("999999"), interfaceName: "SteamInput010"),
            .init(game: .unknown, interfaceName: "SteamUser023"),
        ])

        let unvalidatedNoRef = SteamCompatibilityNotice.make(status: status, games: [], validatedBuild: nil)
        XCTAssertEqual(unvalidatedNoRef?.cause, .unvalidatedSteamBuild(installed: "1800000000", validated: nil))

        let sameBuildStatus = SteamCompatibilityStatus(
            steamBuild: "1794536281",
            features: [.webpatch: EnablerFeatureStatus(
                feature: .webpatch, state: .failed, detail: "no steamui JS patched yet")]
        )
        let sameBuildNotice = SteamCompatibilityNotice.make(status: sameBuildStatus, games: [],
                                                            validatedBuild: "1794536281")
        XCTAssertEqual(sameBuildNotice?.cause, .failureOnValidatedBuild(build: "1794536281"))

        let unknownBuildStatus = SteamCompatibilityStatus(
            steamBuild: nil,
            features: [.webpatch: EnablerFeatureStatus(feature: .webpatch, state: .failed, detail: "miss")]
        )
        let unknownWithValidated = SteamCompatibilityNotice.make(status: unknownBuildStatus, games: [],
                                                                 validatedBuild: "1794536281")
        XCTAssertEqual(unknownWithValidated?.cause, .unknownSteamBuild(validated: "1794536281"))

        let unknownNoValidated = SteamCompatibilityNotice.make(status: unknownBuildStatus, games: [],
                                                               validatedBuild: nil)
        XCTAssertEqual(unknownNoValidated?.cause, .unknownSteamBuild(validated: nil))
    }

    func testCompatibilityNoticePtBRLocalizationsPresentAndAccurate() throws {
        let stringsURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/pt-BR.lproj/Localizable.strings")
        let data = try Data(contentsOf: stringsURL)
        let dict = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String]
        XCTAssertNotNil(dict)

        let keys = [
            "Installed Steam build: %@ (Gluon was validated on %@). A Gluon update is needed.",
            "Installed Steam build: %@ (not validated with this version of Gluon). A Gluon update is needed.",
            "Steam build %@ is supported by this version of Gluon, but a compatibility check failed. Restart Steam or check the logs for details.",
            "Installed Steam build could not be identified (Gluon was validated on %@). Restart Steam or check the logs for details.",
            "Installed Steam build could not be identified. Restart Steam or check the logs for details.",
        ]
        for key in keys {
            let value = dict?[key]
            XCTAssertNotNil(value, "Missing pt-BR translation for: \(key)")
            XCTAssertFalse(value?.isEmpty ?? true)
        }
        let sameBuildPt = dict?[keys[2]] ?? ""
        XCTAssertFalse(sameBuildPt.contains("atualizar o Gluon"))
        let unknownPt = dict?[keys[3]] ?? ""
        XCTAssertFalse(unknownPt.contains("atualizar o Gluon"))
    }
}
