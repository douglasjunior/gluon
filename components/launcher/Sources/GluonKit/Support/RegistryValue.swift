import Foundation

/// One registry value written into a prefix with `wine reg add`.
struct RegistryValue: Equatable {
    /// The value's type and data together, so a DWORD always holds a number.
    enum Data: Equatable {
        case string(String)
        case dword(UInt32)
    }

    var key: String
    var name: String
    var data: Data

    /// The `wine reg add` command line for this value.
    func addCommand(wine: [String]) -> [String] {
        let typeAndData: [String]
        switch data {
        case .string(let text): typeAndData = ["REG_SZ", text]
        case .dword(let number): typeAndData = ["REG_DWORD", String(number)]
        }
        return wine + ["reg", "add", key, "/v", name, "/t", typeAndData[0], "/d", typeAndData[1], "/f"]
    }
}
