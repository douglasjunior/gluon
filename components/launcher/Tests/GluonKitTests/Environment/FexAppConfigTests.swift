import XCTest
@testable import GluonKit

final class FexAppConfigTests: XCTestCase {
    func testTheOptionsBecomeFexsConfigObjectWithSortedKeys() throws {
        XCTAssertEqual(try FexAppConfig(options: ["SMCChecks": "none", "Multiblock": "0"]).json(),
                       "{\n  \"Config\" : {\n    \"Multiblock\" : \"0\",\n    \"SMCChecks\" : \"none\"\n  }\n}\n")
    }
}
