import XCTest
@testable import GluonKit

final class BackendSelectionTests: XCTestCase {
    private func caps(variant: String = "cx", icd: Bool = true, vulkan: Bool = true, gptk: Bool = true)
        -> BackendSelection.Capabilities {
        .init(variant: variant, hasKosmicKrispICD: icd, hasVulkanDriver: vulkan, hasGPTK: gptk)
    }

    private func resolve(_ env: [String: String], _ capabilities: BackendSelection.Capabilities)
        -> BackendSelection.Outcome {
        BackendSelection.resolve(requested: Backends.requested(env: env), capabilities: capabilities)
    }

    func testDefaultsAndCaseInsensitiveRequests() {
        XCTAssertEqual(Backends.requested(env: [:]), Backends(d3d9: "wined3d", d3d11: "dxmt", d3d12: "d3dmetal"))
        XCTAssertEqual(Backends.requested(env: ["GLUON_D3D11": "DXVK"]).d3d11, "dxvk")
    }

    func testFullyCapableInstallationKeepsTheRequest() {
        let outcome = resolve([:], caps())
        XCTAssertEqual(outcome.backends, Backends(d3d9: "wined3d", d3d11: "dxmt", d3d12: "d3dmetal"))
        XCTAssertTrue(outcome.notices.isEmpty)
    }

    func testDxvkNeedsAVulkanDriver() {
        XCTAssertEqual(resolve(["GLUON_D3D9": "dxvk"], caps(vulkan: false)).backends.d3d9, "wined3d")
        XCTAssertEqual(resolve(["GLUON_D3D9": "dxvk"], caps()).backends.d3d9, "dxvk")
    }

    func testMissingGptkFallsBackWithOneNotice() {
        let outcome = resolve(["GLUON_D3D11": "d3dmetal"], caps(gptk: false))
        XCTAssertEqual(outcome.backends, Backends(d3d9: "wined3d", d3d11: "dxmt", d3d12: "vkd3d"))
        XCTAssertEqual(outcome.notices, ["gluon: GPTK not imported, falling back to vkd3d for D3D12\n"])
    }

    func testUpstreamVariantNeverUsesD3DMetal() {
        let withIcd = resolve(["GLUON_D3D11": "d3dmetal"], caps(variant: "upstream"))
        XCTAssertEqual(withIcd.backends, Backends(d3d9: "wined3d", d3d11: "dxmt", d3d12: "vkd3d"))
        XCTAssertEqual(withIcd.notices.count, 2)
        XCTAssertTrue(withIcd.notices[0].contains("using vkd3d for D3D12"))
        XCTAssertTrue(withIcd.notices[1].hasSuffix("using dxmt for D3D11\n"))
        let withoutIcd = resolve([:], caps(variant: "upstream", icd: false))
        XCTAssertEqual(withoutIcd.backends.d3d12, "wined3d")
    }
}
