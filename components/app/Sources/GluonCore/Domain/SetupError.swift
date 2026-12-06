import Foundation
import GluonKit

public struct SetupError: Error, CustomStringConvertible, Equatable {
    /// Marker every permission failure carries, so the UI can point the user at System Settings > App Management.
    private static let permissionDeniedMarker = "Operation not permitted"

    public let message: String

    public init(_ message: String) { self.message = message }

    public var description: String { message }

    /// macOS App Management refused to let a background process modify Steam.app.
    public var isPermissionDenied: Bool { message.contains(Self.permissionDeniedMarker) }

    /// Wraps any error; filesystem permission failures always carry the permission marker.
    public init(wrapping error: Error) {
        if let setupError = error as? SetupError {
            self = setupError
            return
        }
        let nsError = error as NSError
        if Self.isPermissionFailure(nsError)
            || (nsError.userInfo[NSUnderlyingErrorKey] as? NSError).map(Self.isPermissionFailure) == true {
            self.init("\(Self.permissionDeniedMarker): \(nsError.localizedDescription)")
        } else if let failure = error as? SteamCompatMap.Failure {
            self.init(failure.message)
        } else {
            self.init(nsError.localizedDescription)
        }
    }

    private static func isPermissionFailure(_ error: NSError) -> Bool {
        let cocoaDenied = error.domain == NSCocoaErrorDomain
            && (error.code == NSFileWriteNoPermissionError || error.code == NSFileReadNoPermissionError)
        let posixDenied = error.domain == NSPOSIXErrorDomain
            && (error.code == Int(EPERM) || error.code == Int(EACCES))
        return cocoaDenied || posixDenied
    }
}
