import Foundation

extension String {
    /// Strips every trailing occurrence of a single character.
    func removingTrailing(_ character: Character) -> String {
        var s = self
        while s.last == character { s.removeLast() }
        return s
    }
}

extension Array where Element == UInt8 {
    /// Whether `needle` (as UTF-8) occurs anywhere in the bytes. An empty needle always matches.
    func containsUTF8(_ needle: String) -> Bool {
        let n = [UInt8](needle.utf8)
        if n.isEmpty { return true }
        if count < n.count { return false }
        var i = 0
        while i <= count - n.count {
            if self[i] == n[0] && Array(self[i..<(i + n.count)]) == n { return true }
            i += 1
        }
        return false
    }
}
