import Foundation

/// One registry value written into a prefix with `wine reg add`.
struct RegistryValue: Equatable {
    var key: String
    var name: String
    var type: String
    var data: String

    /// The `wine reg add` command line for this value.
    func addCommand(wine: [String]) -> [String] {
        wine + ["reg", "add", key, "/v", name, "/t", type, "/d", data, "/f"]
    }

    /// The line wineserver saves for this value in user.reg or system.reg, so a caller can tell whether a prefix
    /// already holds it without starting Wine. Covers the types Gluon writes: REG_SZ and REG_DWORD.
    var userRegLine: String {
        switch type {
        case "REG_DWORD":
            return "\"\(name)\"=dword:" + String(format: "%08x", UInt32(data) ?? 0)
        default:
            let escaped = data.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            return "\"\(name)\"=\"\(escaped)\""
        }
    }
}
