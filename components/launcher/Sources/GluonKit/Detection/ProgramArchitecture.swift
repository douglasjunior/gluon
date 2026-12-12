import Foundation

/// The CPU architecture of the Windows program Steam asks Gluon to run, read from its PE header. The one owner of
/// this fact: backend availability depends on it (`BackendSelection`).
enum ProgramArchitecture: Equatable {
    /// PE32, machine type i386.
    case x86
    /// PE32+, machine type x86-64.
    case x64
    /// Not a PE file, unreadable, or another machine type: nothing is restricted.
    case unknown

    /// DOS header (up to e_lfanew at 0x3C) plus the PE signature and machine field; a real header fits easily.
    private static let headerBytes = 4096
    private static let peOffsetField = 0x3C
    private static let machineI386: UInt16 = 0x014C
    private static let machineAmd64: UInt16 = 0x8664

    /// The architecture of the program at `path`; `.unknown` when it cannot be read.
    static func of(program path: String) -> ProgramArchitecture {
        FileSystem.readBytes(path, limit: headerBytes).map(ProgramArchitecture.init(peHeader:)) ?? .unknown
    }

    /// Parses the start of a file: "MZ", e_lfanew, "PE\0\0", then the 16-bit machine type (little endian).
    init(peHeader bytes: [UInt8]) {
        func word(_ offset: Int) -> Int? {
            offset + 2 <= bytes.count ? Int(bytes[offset]) | Int(bytes[offset + 1]) << 8 : nil
        }
        guard word(0) == 0x5A4D, let low = word(Self.peOffsetField), let high = word(Self.peOffsetField + 2) else {
            self = .unknown
            return
        }
        let peOffset = low | high << 16
        guard word(peOffset) == 0x4550, word(peOffset + 2) == 0, let machine = word(peOffset + 4) else {
            self = .unknown
            return
        }
        switch UInt16(machine) {
        case Self.machineI386: self = .x86
        case Self.machineAmd64: self = .x64
        default: self = .unknown
        }
    }
}
