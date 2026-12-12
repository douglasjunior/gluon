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
}
