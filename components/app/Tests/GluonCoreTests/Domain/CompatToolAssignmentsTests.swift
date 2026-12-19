import XCTest
@testable import GluonCore

final class CompatToolAssignmentsTests: XCTestCase {
    private func assignments(_ entries: String) -> CompatToolAssignments {
        CompatToolAssignments(configText: """
        "InstallConfigStore" { "Software" { "Valve" { "Steam" { "CompatToolMapping" {
        \(entries)
        } } } } }
        """, tool: "gluon_proton")
    }

    func testSplitsTheToolsAppsFromOtherToolsApps() {
        let result = assignments("""
          "0" { "name" "gluon_proton" "priority" "75" }
          "42" { "name" "gluon_proton" }
          "43" { "name" "proton_9" }
        """)
        XCTAssertTrue(result.isGlobalDefault)
        XCTAssertEqual(result.apps, ["42"])
        XCTAssertEqual(result.otherToolApps, ["43"])
    }

    func testAnotherToolAsGlobalDefaultIsNotAnAppOfIt() {
        let result = assignments(#""0" { "name" "proton_9" "priority" "75" }"#)
        XCTAssertFalse(result.isGlobalDefault)
        XCTAssertTrue(result.otherToolApps.isEmpty)
    }

    /// Steam writes an entry with an empty name for a game whose Compatibility tab was opened and left on the default.
    func testAnEmptyToolNameIsNoToolOfItsOwn() {
        let result = assignments("""
          "0" { "name" "" "config" "" "priority" "75" }
          "60" { "name" "" "config" "" "priority" "250" }
        """)
        assertNothingAssigned(result)
    }

    func testAConfigWithoutMappingAssignsNothing() {
        assertNothingAssigned(CompatToolAssignments(configText: #""InstallConfigStore" { }"#, tool: "gluon_proton"))
    }

    private func assertNothingAssigned(_ result: CompatToolAssignments, line: UInt = #line) {
        XCTAssertFalse(result.isGlobalDefault, line: line)
        XCTAssertTrue(result.apps.isEmpty, line: line)
        XCTAssertTrue(result.otherToolApps.isEmpty, line: line)
    }
}
