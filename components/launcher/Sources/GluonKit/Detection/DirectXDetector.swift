/// Finds which Direct3D generations a game executable names.
///
/// A PE file stores every DLL it can load as text: in the import table, in the delay-load table and in the string
/// literals passed to `LoadLibrary` (ANSI or UTF-16). Looking for `<name>.dll` tokens in the bytes therefore covers
/// all three without parsing the headers, which also keeps it working on executables with an unusual layout. The
/// result is a hint, not proof: a name can be present without the game ever using that path.
enum DirectXDetector {
    private static let maxImageBytes = 512 << 20
    private static let maxNameLength = 16
    private static let extensionBytes = Array(".dll".utf8)

    /// The generations whose DLL names appear in the executable, ascending. Empty when it cannot be read.
    static func scan(exe: String) -> [DirectXVersion] {
        guard let bytes = FileSystem.readBytes(exe, limit: maxImageBytes) else { return [] }
        return versions(in: bytes)
    }

    static func versions(in image: [UInt8]) -> [DirectXVersion] {
        let names = dllNames(in: image, width: 1).union(dllNames(in: image, width: 2))
        return Set(names.compactMap(DirectXVersion.owning(dll:))).sorted()
    }

    /// Lowercase `<name>` of every `<name>.dll` token, where a character is `width` bytes wide (1: ANSI, 2: UTF-16LE
    /// with a zero high byte).
    static func dllNames(in image: [UInt8], width: Int) -> Set<String> {
        let reach = (extensionBytes.count - 1) * width + width - 1
        var names = Set<String>()
        var dot = 0
        while dot + reach < image.count {
            defer { dot += 1 }
            guard image[dot] == UInt8(ascii: "."), matchesExtension(image, at: dot, width: width) else { continue }
            if let name = name(before: dot, in: image, width: width) { names.insert(name) }
        }
        return names
    }

    private static func matchesExtension(_ image: [UInt8], at dot: Int, width: Int) -> Bool {
        extensionBytes.indices.allSatisfy { index in
            let position = dot + index * width
            return lower(image[position]) == extensionBytes[index] && (width == 1 || image[position + 1] == 0)
        }
    }

    /// The identifier characters that end right before `dot`, or nil when there are none or too many to be a name.
    private static func name(before dot: Int, in image: [UInt8], width: Int) -> String? {
        var characters: [UInt8] = []
        var position = dot - width
        // For UTF-16 the byte after each character (still before `dot`) must be its zero high byte.
        while position >= 0, characters.count <= maxNameLength, isNameCharacter(image[position]),
              width == 1 || image[position + 1] == 0 {
            characters.append(lower(image[position]))
            position -= width
        }
        guard !characters.isEmpty, characters.count <= maxNameLength else { return nil }
        return String(characters.reversed().map { Character(UnicodeScalar($0)) })
    }

    private static func isNameCharacter(_ byte: UInt8) -> Bool {
        (byte >= 48 && byte <= 57) || (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122) || byte == 95
    }

    private static func lower(_ byte: UInt8) -> UInt8 { (byte >= 65 && byte <= 90) ? byte + 32 : byte }
}
