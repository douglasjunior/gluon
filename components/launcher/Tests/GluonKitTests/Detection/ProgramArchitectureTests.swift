import XCTest
@testable import GluonKit

final class ProgramArchitectureTests: XCTestCase {
    var tmp = ""
    override func setUp() { tmp = makeTemp() }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    /// The smallest header the reader needs: "MZ", e_lfanew at 0x3C, then "PE\0\0" and the machine type.
    private func peHeader(machine: UInt16, peOffset: UInt32 = 0x80) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: Int(peOffset) + 6)
        bytes[0] = 0x4D
        bytes[1] = 0x5A
        for shift in 0..<4 { bytes[0x3C + shift] = UInt8((peOffset >> (8 * UInt32(shift))) & 0xFF) }
        bytes.replaceSubrange(Int(peOffset)..<Int(peOffset) + 4, with: [0x50, 0x45, 0, 0])
        bytes[Int(peOffset) + 4] = UInt8(machine & 0xFF)
        bytes[Int(peOffset) + 5] = UInt8(machine >> 8)
        return bytes
    }

    func testReadsTheMachineTypeOfPE32AndPE32Plus() {
        XCTAssertEqual(ProgramArchitecture(peHeader: peHeader(machine: 0x014C)), .x86)
        XCTAssertEqual(ProgramArchitecture(peHeader: peHeader(machine: 0x8664)), .x64)
        XCTAssertEqual(ProgramArchitecture(peHeader: peHeader(machine: 0x8664, peOffset: 0x118)), .x64)
    }

    func testAnythingElseIsUnknown() {
        XCTAssertEqual(ProgramArchitecture(peHeader: peHeader(machine: 0xAA64)), .unknown)
        XCTAssertEqual(ProgramArchitecture(peHeader: []), .unknown)
        XCTAssertEqual(ProgramArchitecture(peHeader: [0x7F, 0x45, 0x4C, 0x46]), .unknown)
        var noSignature = peHeader(machine: 0x014C)
        noSignature[0x80] = 0
        XCTAssertEqual(ProgramArchitecture(peHeader: noSignature), .unknown)
        // e_lfanew points past the bytes that were read
        XCTAssertEqual(ProgramArchitecture(peHeader: Array(peHeader(machine: 0x014C).prefix(0x40))), .unknown)
    }

    func testReadsAFileAndTreatsAMissingOneAsUnknown() throws {
        let exe = FileSystem.join(tmp, "game.exe")
        try Data(peHeader(machine: 0x014C)).write(to: URL(fileURLWithPath: exe))
        XCTAssertEqual(ProgramArchitecture.of(program: exe), .x86)
        XCTAssertEqual(ProgramArchitecture.of(program: FileSystem.join(tmp, "missing.exe")), .unknown)
        write(FileSystem.join(tmp, "notes.txt"), "not a program")
        XCTAssertEqual(ProgramArchitecture.of(program: FileSystem.join(tmp, "notes.txt")), .unknown)
    }
}
