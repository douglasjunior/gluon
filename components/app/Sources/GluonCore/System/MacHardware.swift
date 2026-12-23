import Foundation

/// What this Mac is, for a problem report.
public enum MacHardware {
    /// Model identifier, chip and memory, such as "Mac16,8, Apple M4 Pro, 24 GB".
    public static func summary() -> String {
        let memory = "\(ProcessInfo.processInfo.physicalMemory >> 30) GB"
        return ([text("hw.model"), text("machdep.cpu.brand_string")].compactMap { $0 } + [memory])
            .joined(separator: ", ")
    }

    private static func text(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctlbyname(name, &bytes, &size, nil, 0) == 0 else { return nil }
        return String(bytes: bytes.prefix { $0 != 0 }, encoding: .utf8)
    }
}
