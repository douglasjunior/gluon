import Foundation
import XCTest
@testable import GluonCore

final class AnchorSyncPlanTests: XCTestCase {
    func testPlanRemovesOnlyUnmodifiedStaleAndPreservesUserFiles() {
        let existing = AnchorManifest(files: [
            "1700000000.json": "hash-old",
            "1700000001.json": "hash-modified",
            "1700000002.json": "hash-already-gone",
        ])
        let plan = AnchorSyncPlanner.plan(
            sourceHashes: ["1794536281.json": "hash-new"],
            existingManifest: existing,
            destinationHashes: [
                "1700000000.json": "hash-old",
                "1700000001.json": "user-edited-hash",
                "1700000002.json": nil,
                "1800000000.json": "user-added",
            ]
        )
        XCTAssertEqual(plan.removeStale, ["1700000000.json"])
        XCTAssertEqual(plan.copyFromSource, ["1794536281.json"])
        XCTAssertEqual(plan.nextManifest.files["1794536281.json"], "hash-new")
        XCTAssertEqual(plan.nextManifest.files["1700000001.json"], "hash-modified")
        XCTAssertNil(plan.nextManifest.files["1700000000.json"])
        XCTAssertNil(plan.nextManifest.files["1700000002.json"])
    }

    func testAnchorManifestDecodesFlatAndKeyedFormats() throws {
        let flatData = Data("{\"1794536281.json\":\"abc\"}".utf8)
        let flat = try JSONDecoder().decode(AnchorManifest.self, from: flatData)
        XCTAssertEqual(flat.files, ["1794536281.json": "abc"])

        let encoded = try JSONEncoder().encode(flat)
        let roundTrip = try JSONDecoder().decode(AnchorManifest.self, from: encoded)
        XCTAssertEqual(roundTrip, flat)
    }

    func testLatestValidatedBuildSelectsHighestNumericJson() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        XCTAssertNil(AnchorSync.latestValidatedBuild(in: dir))
        try Data("{}".utf8).write(to: dir.appendingPathComponent("1790000000.json"))
        try Data("{}".utf8).write(to: dir.appendingPathComponent("1794536281.json"))
        try Data("{}".utf8).write(to: dir.appendingPathComponent(AnchorManifest.filename))
        try Data("{}".utf8).write(to: dir.appendingPathComponent("notes.json"))
        XCTAssertEqual(AnchorSync.latestValidatedBuild(in: dir), "1794536281")
    }
}
