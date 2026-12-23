import Foundation

/// A FEX app config: the JSON FEX reads from `AppConfig/<program>.json`.
struct FexAppConfig: Encodable {
    /// FEX option -> value.
    let options: [String: String]

    private enum CodingKeys: String, CodingKey {
        case options = "Config"
    }

    /// The file's text, with the keys sorted so that it only changes when the options do.
    func json() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        // JSONEncoder writes UTF-8, so nothing is replaced here.
        // swiftlint:disable:next optional_data_string_conversion
        return String(decoding: try encoder.encode(self), as: UTF8.self) + "\n"
    }
}
