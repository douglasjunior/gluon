import XCTest
@testable import GluonKit

final class BackendSelectionTests: XCTestCase {
    private func caps(variant: WineVariant = .codeWeavers, icd: Bool = true, vulkan: Bool = true, gptk: Bool = true,
                      program: ProgramArchitecture = .x64) -> BackendSelection.Capabilities {
        .init(variant: variant, hasKosmicKrispICD: icd, hasVulkanDriver: vulkan, hasGPTK: gptk, program: program)
    }

    private func resolve(_ env: [String: String], _ capabilities: BackendSelection.Capabilities)
        -> BackendSelection.Outcome {
        BackendSelection.resolve(requested: Backends.requested(env: env).backends, capabilities: capabilities)
    }

    func testDefaultsAndCaseInsensitiveRequests() {
        XCTAssertEqual(Backends.requested(env: [:]).backends, Backends(d3d9: .wined3d, d3d11: .dxmt, d3d12: .d3dmetal))
        XCTAssertEqual(Backends.requested(env: ["GLUON_D3D11": "DXVK"]).backends.d3d11, .dxvk)
        XCTAssertTrue(Backends.requested(env: ["GLUON_D3D11": "DXVK"]).notices.isEmpty)
        let empty = Backends.requested(env: ["GLUON_D3D11": ""])
        XCTAssertEqual(empty.backends.d3d11, .dxmt)
        XCTAssertTrue(empty.notices.isEmpty)
    }

    func testUnknownOrMismatchedRequestsGetTheDefaultAndANotice() {
        let typo = Backends.requested(env: ["GLUON_D3D11": "dxmtt"])
        XCTAssertEqual(typo.backends.d3d11, .dxmt)
        XCTAssertEqual(typo.notices, ["gluon: GLUON_D3D11=dxmtt is not a D3D11 backend, using dxmt\n"])
        let wrongGeneration = Backends.requested(env: ["GLUON_D3D9": "dxmt"])
        XCTAssertEqual(wrongGeneration.backends.d3d9, .wined3d)
        XCTAssertEqual(wrongGeneration.notices, ["gluon: GLUON_D3D9=dxmt is not a D3D9 backend, using wined3d\n"])
    }

    func testFullyCapableInstallationKeepsTheRequest() {
        let outcome = resolve([:], caps())
        XCTAssertEqual(outcome.backends, Backends(d3d9: .wined3d, d3d11: .dxmt, d3d12: .d3dmetal))
        XCTAssertTrue(outcome.notices.isEmpty)
    }

    func testDxvkNeedsAVulkanDriverForD3D9AndD3D11() {
        let noVulkan = resolve(["GLUON_D3D9": "dxvk", "GLUON_D3D11": "dxvk"], caps(vulkan: false))
        XCTAssertEqual(noVulkan.backends, Backends(d3d9: .wined3d, d3d11: .dxmt, d3d12: .d3dmetal))
        XCTAssertEqual(noVulkan.notices, [
            "gluon: no Vulkan driver available, using wined3d for D3D9\n",
            "gluon: no Vulkan driver available, using dxmt for D3D11\n",
        ])
        let withVulkan = resolve(["GLUON_D3D9": "dxvk"], caps())
        XCTAssertEqual(withVulkan.backends.d3d9, .dxvk)
        XCTAssertTrue(withVulkan.notices.isEmpty)
    }

    func testMissingGptkFallsBackToWhatTheInstallationCanRun() {
        let withIcd = resolve(["GLUON_D3D11": "d3dmetal"], caps(gptk: false))
        XCTAssertEqual(withIcd.backends, Backends(d3d9: .wined3d, d3d11: .dxmt, d3d12: .vkd3d))
        XCTAssertEqual(withIcd.notices, [
            "gluon: GPTK not imported, using dxmt for D3D11\n",
            "gluon: GPTK not imported, using vkd3d for D3D12\n",
        ])
        // vkd3d-proton needs KosmicKrisp: without it D3D12 goes to wined3d instead of a backend that cannot start.
        XCTAssertEqual(resolve([:], caps(icd: false, gptk: false)).backends.d3d12, .wined3d)
    }

    func testUpstreamVariantNeverUsesD3DMetal() {
        let withIcd = resolve(["GLUON_D3D11": "d3dmetal"], caps(variant: .upstream))
        XCTAssertEqual(withIcd.backends, Backends(d3d9: .wined3d, d3d11: .dxmt, d3d12: .vkd3d))
        XCTAssertEqual(withIcd.notices, [
            "gluon: D3DMetal is not supported on the Wine 11 variant, using dxmt for D3D11\n",
            "gluon: D3DMetal is not supported on the Wine 11 variant, using vkd3d for D3D12\n",
        ])
        XCTAssertEqual(resolve([:], caps(variant: .upstream, icd: false)).backends.d3d12, .wined3d)
    }

    func testAnExplicitVkd3dRequestNeedsKosmicKrisp() {
        let outcome = resolve(["GLUON_D3D12": "vkd3d"], caps(icd: false))
        XCTAssertEqual(outcome.backends.d3d12, .wined3d)
        XCTAssertEqual(outcome.notices, ["gluon: no Vulkan 1.3 driver (KosmicKrisp) available, using wined3d for D3D12\n"])
    }

    func testD3DMetalCannotServeA32BitProgram() {
        let reason = "gluon: D3DMetal has no 32-bit support"
        let d3d11 = resolve(["GLUON_D3D11": "d3dmetal"], caps(program: .x86))
        XCTAssertEqual(d3d11.backends.d3d11, .dxmt)
        XCTAssertEqual(d3d11.notices, [
            "\(reason), using dxmt for D3D11\n",
            "\(reason), using vkd3d for D3D12\n",
        ])
        // the default D3D12 backend falls back by the usual order
        XCTAssertEqual(resolve([:], caps(icd: false, program: .x86)).backends.d3d12, .wined3d)
        // and the architecture, not the missing GPTK, is the reason given
        XCTAssertEqual(resolve(["GLUON_D3D11": "d3dmetal"], caps(gptk: false, program: .x86)).notices.first,
                       "\(reason), using dxmt for D3D11\n")
    }

    func testD3DMetalIsKeptForA64BitOrUnknownProgram() {
        for program in [ProgramArchitecture.x64, .unknown] {
            let outcome = resolve(["GLUON_D3D11": "d3dmetal"], caps(program: program))
            XCTAssertEqual(outcome.backends, Backends(d3d9: .wined3d, d3d11: .d3dmetal, d3d12: .d3dmetal))
            XCTAssertTrue(outcome.notices.isEmpty)
        }
    }

    func testOtherBackendsDoNotDependOnTheArchitecture() {
        let outcome = resolve(["GLUON_D3D9": "dxvk", "GLUON_D3D11": "dxvk"], caps(program: .x86))
        XCTAssertEqual(outcome.backends.d3d9, .dxvk)
        XCTAssertEqual(outcome.backends.d3d11, .dxvk)
    }
}
