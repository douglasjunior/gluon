import Foundation

/// Pure rules for recognising a Direct3D 12 title from names and file contents.
extension D3D12Detector {
    /// A file or directory name that suggests D3D12.
    static func hint(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.contains("dx12") || lower.contains("d3d12") || lower.contains("d3d_12")
    }

    /// The Direct3D version a game's own command line asks for.
    enum RendererRequest: Equatable {
        /// A switch that selects Direct3D 12; `argument` is the switch as it was written.
        case direct3D12(argument: String)
        case direct3D11
    }

    /// The switches Gluon recognises: Unreal's `-dx12`/`-d3d12` and `-dx11`/`-d3d11`, Unity's `-force-d3d12` and
    /// `-force-d3d11`. Compared whole and case-insensitively. Other spellings (such as `/dx12`) are not recognised.
    private static let direct3D12Switches: Set<String> = ["-dx12", "-d3d12", "-force-d3d12"]
    private static let direct3D11Switches: Set<String> = ["-dx11", "-d3d11", "-force-d3d11"]

    /// The switch among the game's own arguments (the program excluded) that names a version, as it was written, or
    /// nil when none does. When switches conflict, Gluon's rule is that the last one wins.
    static func rendererSwitch(in arguments: ArraySlice<String>) -> String? {
        arguments.last {
            let lower = $0.lowercased()
            return direct3D12Switches.contains(lower) || direct3D11Switches.contains(lower)
        }
    }

    /// What `rendererSwitch` asks for.
    static func rendererRequest(in arguments: ArraySlice<String>) -> RendererRequest? {
        guard let argument = rendererSwitch(in: arguments) else { return nil }
        return direct3D12Switches.contains(argument.lowercased()) ? .direct3D12(argument: argument) : .direct3D11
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
