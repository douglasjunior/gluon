import Foundation

/// A failed system call, formatted like Python's OSError so action logs and messages stay familiar.
struct OSErr: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) { self.description = description }

    static func errno(_ code: Int32, _ path: String) -> OSErr {
        OSErr("[Errno \(code)] \(String(cString: strerror(code))): '\(path)'")
    }
}
