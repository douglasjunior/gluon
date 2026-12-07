import Foundation

/// Decodes arbitrary byte sequences as UTF-8, replacing ill-formed subsequences with `U+FFFD`
/// so surrounding output from external tools is never discarded.
public enum LossyUTF8 {
    public static func decode<C: Collection>(_ bytes: C) -> String where C.Element == UInt8 {
        var result = ""
        result.reserveCapacity(bytes.count)
        var decoder = Unicode.UTF8()
        var iterator = bytes.makeIterator()
        while true {
            switch decoder.decode(&iterator) {
            case .scalarValue(let scalar):
                result.unicodeScalars.append(scalar)
            case .emptyInput:
                return result
            case .error:
                result.append("\u{FFFD}")
            }
        }
    }
}
