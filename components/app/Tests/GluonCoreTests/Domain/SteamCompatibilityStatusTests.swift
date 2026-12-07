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
        XCTAssertEqual(onlyUnknown.steamBuild, "unknown")
    }

    func testFailedFeaturesSortedAndMissingGameRefsMapped() {
        let games = [GameEntry(id: "424840", name: "Little Nightmares", lastPlayed: nil, sizeOnDisk: nil,
                               isDefault: true)]
        let status = SteamCompatibilityStatus(
            steamBuild: "1800000000",
            features: [
                .terminateFallback: EnablerFeatureStatus(
                    feature: .terminateFallback, state: .failed, steamBuild: "1800000000", detail: "anchor not found"),
                .compatEnable: EnablerFeatureStatus(
                    feature: .compatEnable, state: .failed, steamBuild: "1800000000", detail: "anchor not found"),
            ],
            missingInterfaces: [
                MissingInterfaceReport(appID: "424840", interfaceName: "SteamUtils099"),
                MissingInterfaceReport(appID: "999999", interfaceName: "SteamInput010"),
                MissingInterfaceReport(appID: "unknown", interfaceName: "SteamUser023"),
            ]
        )
        let notice = SteamCompatibilityNotice.make(status: status, games: games, validatedBuild: "1794536281")
        XCTAssertEqual(notice?.failedFeatures, [.compatEnable, .terminateFallback])
        XCTAssertEqual(notice?.installedBuild, "1800000000")
        XCTAssertEqual(notice?.validatedBuild, "1794536281")
        XCTAssertEqual(notice?.missingInterfaces, [
            .init(game: .named("Little Nightmares"), interfaceName: "SteamUtils099"),
            .init(game: .appID("999999"), interfaceName: "SteamInput010"),
            .init(game: .unknown, interfaceName: "SteamUser023"),
        ])

        let unknownBuildStatus = SteamCompatibilityStatus(
            steamBuild: "unknown",
            features: [.webpatch: EnablerFeatureStatus(
                feature: .webpatch, state: .failed, steamBuild: "unknown", detail: "miss")]
        )
        let noInstalledNotice = SteamCompatibilityNotice.make(status: unknownBuildStatus, games: [],
                                                              validatedBuild: "1794536281")
        XCTAssertNil(noInstalledNotice?.installedBuild)
    }
}
