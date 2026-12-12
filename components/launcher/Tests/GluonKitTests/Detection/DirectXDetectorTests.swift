import XCTest
@testable import GluonKit

/// Executables are synthetic: a DOS header, a PE signature and the text a real file would carry for each way of
/// naming a DLL.
final class DirectXDetectorTests: XCTestCase {
    var tmp = ""
    override func setUp() { tmp = makeTemp() }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    private func image(ansi: [String] = [], utf16: [String] = []) -> [UInt8] {
        var bytes = Array("MZ".utf8) + [UInt8](repeating: 0, count: 62) + Array("PE\0\0".utf8)
        for name in ansi { bytes += Array(name.utf8) + [0, 0x90] }
        for name in utf16 { bytes += name.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] } + [0, 0] }
        return bytes
    }

    func testImportTableNamesGiveEachGeneration() {
        let bytes = image(ansi: ["KERNEL32.dll", "D3D9.DLL", "d3d10.dll", "d3d10_1.dll", "D3D11.dll"])
        XCTAssertEqual(DirectXDetector.versions(in: bytes), [.d3d9, .d3d10, .d3d11])
    }

    func testD3D10CoreAloneIsDirect3D10() {
        XCTAssertEqual(DirectXDetector.versions(in: image(ansi: ["d3d10core.dll"])), [.d3d10])
    }

    func testUtf16LoadLibraryLiteralCounts() {
        XCTAssertEqual(DirectXDetector.versions(in: image(utf16: ["d3d9.dll"])), [.d3d9])
        XCTAssertEqual(DirectXDetector.versions(in: image(ansi: ["d3d9.dll"], utf16: ["D3D11.dll"])), [.d3d9, .d3d11])
    }

    func testOnlyWholeNamesCount() {
        // d3dx9_43 and a longer identifier must not read as d3d9 / d3d11, and a bare name without .dll is not a load.
        let bytes = image(ansi: ["d3dx9_43.dll", "mod_d3d11x.dll", "d3d9", "xd3d9.dll", "d3d12.dll", "dxgi.dll"])
        XCTAssertEqual(DirectXDetector.versions(in: bytes), [])
    }

    func testNameAtTheEndOfTheFileAndShortFiles() {
        XCTAssertEqual(DirectXDetector.versions(in: Array("d3d11.dll".utf8)), [.d3d11])
        XCTAssertEqual(DirectXDetector.versions(in: Array("d3d11.dl".utf8)), [])
        XCTAssertEqual(DirectXDetector.versions(in: []), [])
        XCTAssertEqual(DirectXDetector.versions(in: [0x2E]), [])
    }

    func testScanReadsTheFileAndAMissingFileHasNoGenerations() {
        let exe = FileSystem.join(tmp, "game.exe")
        try! Data(image(ansi: ["d3d9.dll", "d3d10.dll"])).write(to: URL(fileURLWithPath: exe))
        XCTAssertEqual(DirectXDetector.scan(exe: exe), [.d3d9, .d3d10])
        XCTAssertEqual(DirectXDetector.scan(exe: FileSystem.join(tmp, "missing.exe")), [])
    }

    func testEveryGenerationOwnsItsDllsOnce() {
        let all = DirectXVersion.allCases.flatMap(\.dllNames)
        XCTAssertEqual(all.count, Set(all).count)
        for version in DirectXVersion.allCases {
            for name in version.dllNames { XCTAssertEqual(DirectXVersion.owning(dll: name), version) }
        }
    }
}
