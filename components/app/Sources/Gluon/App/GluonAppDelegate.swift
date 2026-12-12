import AppKit

extension Notification.Name {
    /// The launcher ran `open -g` on a Gluon that was already running, after a game closed with an error.
    static let gluonOpenedAgain = Notification.Name("io.github.douglasjunior.gluon.openedAgain")
}

final class GluonAppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        NotificationCenter.default.post(name: .gluonOpenedAgain, object: nil)
        return true
    }
}
