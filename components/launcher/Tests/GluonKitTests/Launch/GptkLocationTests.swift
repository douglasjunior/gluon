import XCTest
@testable import GluonKit

final class GptkLocationTests: XCTestCase {
    func testAnEmptyToolkitFolderIsNotAnImport() {
        let tmp = makeTemp()
        defer { try? FileManager.default.removeItem(atPath: tmp) }
        let runtime = FileSystem.join(tmp, "rt"), appSupport = FileSystem.join(tmp, "support")
        mkdir(FileSystem.join(runtime, "lib", "gptk"))   // left behind by an import that failed
        XCTAssertNil(GptkLocation.find(runtime: runtime, env: [:], appSupport: appSupport))
        XCTAssertEqual(GptkLocation.path(runtime: runtime, env: [:], appSupport: appSupport),
                       FileSystem.join(runtime, "lib", "gptk"))
        write(FileSystem.join(appSupport, "gptk", "wine", "d3d12.dll"))
        XCTAssertEqual(GptkLocation.find(runtime: runtime, env: [:], appSupport: appSupport),
                       FileSystem.join(appSupport, "gptk"))
    }
}
