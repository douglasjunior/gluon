import Foundation

/// Pure rules for recognising a Direct3D 12 title from names and file contents.
extension D3D12Detector {
    /// A file or directory name that suggests D3D12.
    static func hint(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.contains("dx12") || lower.contains("d3d12") || lower.contains("d3d_12")
    }

    /// regex DefaultGraphicsRHI\s*=\s*DefaultGraphicsRHI_DX12 (ASCII case-insensitive) over bytes.
    static func matchesUEDx12(_ bytes: [UInt8]) -> Bool {
        func lower(_ byte: UInt8) -> UInt8 { (byte >= 65 && byte <= 90) ? byte + 32 : byte }
        func isWhitespace(_ byte: UInt8) -> Bool { byte == 32 || (byte >= 9 && byte <= 13) }
        let equals = UInt8(ascii: "=")
        let key = Array("defaultgraphicsrhi".utf8)
        let value = Array("defaultgraphicsrhi_dx12".utf8)
        let count = bytes.count

        func matches(_ word: [UInt8], at start: Int) -> Bool {
            start + word.count <= count && (0..<word.count).allSatisfy { lower(bytes[start + $0]) == word[$0] }
        }
        func skipWhitespace(from start: Int) -> Int {
            var index = start
            while index < count && isWhitespace(bytes[index]) { index += 1 }
            return index
        }

        for start in 0..<count where matches(key, at: start) {
            let afterKey = skipWhitespace(from: start + key.count)
            guard afterKey < count && bytes[afterKey] == equals else { continue }
            if matches(value, at: skipWhitespace(from: afterKey + 1)) { return true }
        }
        return false
    }

    /// The Steam install directory (steamapps/common/<game>) that contains exe, else the exe's own directory.
    static func gameRoot(_ exe: String) -> String {
        let parts = FileSystem.absolutePath(exe).components(separatedBy: "/")
        let lower = parts.map { $0.lowercased() }
        let insideSteamLibrary = lower.dropLast(2).contains("common") && lower.contains("steamapps")
        if insideSteamLibrary, let common = lower.lastIndex(of: "common"), common + 1 < parts.count - 1 {
            return parts[...(common + 1)].joined(separator: "/")
        }
        return FileSystem.dirname(FileSystem.absolutePath(exe))
    }
}
