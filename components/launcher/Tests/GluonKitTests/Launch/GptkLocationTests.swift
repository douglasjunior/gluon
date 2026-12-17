import XCTest
@testable import GluonKit

final class GptkLocationTests: XCTestCase {
    func testTheToolkitLivesInTheDataFolderUnlessOverridden() {
        XCTAssertEqual(GptkLocation.path(env: [:], appSupport: "/s"), "/s/gptk")
        XCTAssertEqual(GptkLocation.path(env: ["GLUON_GPTK_DIR": ""], appSupport: "/s"), "/s/gptk")
        XCTAssertEqual(GptkLocation.path(env: ["GLUON_GPTK_DIR": "/x/y"], appSupport: "/s"), "/x/y")
    }

    func testAnEmptyToolkitFolderIsNotAnImport() {
        let tmp = makeTemp()
        defer { try? FileManager.default.removeItem(atPath: tmp) }
        let appSupport = FileSystem.join(tmp, "support")
        XCTAssertNil(GptkLocation.find(env: [:], appSupport: appSupport))
        mkdir(FileSystem.join(appSupport, "gptk"))   // left behind by an import that failed
        write(FileSystem.join(appSupport, "gptk", ".DS_Store"))
        XCTAssertNil(GptkLocation.find(env: [:], appSupport: appSupport))
        write(FileSystem.join(appSupport, "gptk", "wine", "d3d12.dll"))
        XCTAssertEqual(GptkLocation.find(env: [:], appSupport: appSupport), FileSystem.join(appSupport, "gptk"))
    }

    func testTheOverrideReplacesTheDataFolder() {
        let tmp = makeTemp()
        defer { try? FileManager.default.removeItem(atPath: tmp) }
        let other = FileSystem.join(tmp, "other")
        write(FileSystem.join(tmp, "support", "gptk", "wine", "d3d12.dll"))
        XCTAssertNil(GptkLocation.find(env: ["GLUON_GPTK_DIR": other], appSupport: FileSystem.join(tmp, "support")))
        write(FileSystem.join(other, "wine", "d3d12.dll"))
        XCTAssertEqual(GptkLocation.find(env: ["GLUON_GPTK_DIR": other], appSupport: FileSystem.join(tmp, "support")),
                       other)
    }
}
