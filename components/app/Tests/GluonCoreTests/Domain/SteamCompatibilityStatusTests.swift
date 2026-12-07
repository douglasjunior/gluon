import Foundation
import XCTest
@testable import GluonCore

final class SteamCompatibilityStatusTests: XCTestCase {
    func testParseLatestSteamStartResetsEnablerFeatures() {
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
        XCTAssertEqual(status.features["compat_enable"]?.state, .ok)
        XCTAssertEqual(status.features["webpatch"]?.state, .ok)
        XCTAssertEqual(status.missingInterfaces, [MissingInterfaceReport(appID: "424840", interfaceName: "SteamUtils099")])
    }

    func testNoticeIsNilWhenAllOk() {
        let status = SteamCompatibilityStatus(
            steamBuild: "1794536281",
            features: ["compat_enable": EnablerFeatureStatus(feature: "compat_enable", state: .ok,
                                                             steamBuild: "1794536281", detail: "ok")]
        )
        XCTAssertNil(SteamCompatibilityNotice.make(status: status, games: []))
    }

    func testNoticeIncludesFailedFeatureMissingInterfaceAndBuilds() {
        let games = [GameEntry(id: "424840", name: "Little Nightmares", lastPlayed: nil, sizeOnDisk: nil,
                               isDefault: true)]
        let status = SteamCompatibilityStatus(
            steamBuild: "1800000000",
            features: ["terminate_fallback": EnablerFeatureStatus(
                feature: "terminate_fallback", state: .failed, steamBuild: "1800000000", detail: "anchor not found")],
            missingInterfaces: [
                MissingInterfaceReport(appID: "424840", interfaceName: "SteamUtils099"),
                MissingInterfaceReport(appID: "999999", interfaceName: "SteamInput010")
            ]
        )
        let notice = SteamCompatibilityNotice.make(status: status, games: games, validatedBuild: "1794536281")
        XCTAssertNotNil(notice)
        XCTAssertEqual(notice?.title, "Steam compatibility")
        XCTAssertTrue(notice?.summary.contains("Stop button process termination") == true)
        XCTAssertTrue(notice?.summary.contains("Little Nightmares (missing SteamUtils099)") == true)
        XCTAssertTrue(notice?.summary.contains("App 999999 (missing SteamInput010)") == true)
        XCTAssertTrue(notice?.detail.contains("1800000000") == true)
        XCTAssertTrue(notice?.detail.contains("1794536281") == true)
        XCTAssertTrue(notice?.detail.contains("Gluon update is needed") == true)
    }
}
