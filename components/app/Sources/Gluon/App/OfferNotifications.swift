import UserNotifications
import GluonCore
import GluonKit

/// Identifiers shared with the delegate callbacks, which run off the main actor.
private enum Identifier {
    static let categoryPrefix = "directx-offer-"
    static let useAction = "use-lower-directx"
    static let notNowAction = "not-now"
    static let appIdKey = "appId"
}

/// The macOS notification that offers a game's lower DirectX path, with "Use DirectX N" and "Not now". Only Gluon.app
/// can post it: the launcher is a bare command-line tool without a bundle.
@MainActor
final class OfferNotifications: NSObject, UNUserNotificationCenterDelegate {
    enum Answer {
        /// The "Use DirectX N" button.
        case use
        case notNow
        /// The notification itself was clicked: show the window with both choices.
        case open
    }

    var onAnswer: ((String, Answer) -> Void)?

    /// Posts the notification. False when it could not be shown (no app bundle, as in `swift run`, or the user did not
    /// allow notifications), so the caller shows the window instead. The system asks for permission only the first
    /// time.
    func deliver(_ offer: DirectXOffer) async -> Bool {
        guard Bundle.main.bundleIdentifier != nil else { return false }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories(Set(DirectXVersion.allCases.map(Self.category)))
        guard await isAllowed(center) else { return false }
        let content = UNMutableNotificationContent()
        content.title = offer.gameName
        content.body = offer.message
        content.categoryIdentifier = Identifier.categoryPrefix + String(offer.lower.rawValue)
        content.userInfo = [Identifier.appIdKey: offer.id]
        do {
            try await center.add(UNNotificationRequest(identifier: offer.id, content: content, trigger: nil))
            return true
        } catch {
            return false
        }
    }

    /// Removes the notification once the offer was answered somewhere else.
    func withdraw(appId: String) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [appId])
    }

    private func isAllowed(_ center: UNUserNotificationCenter) async -> Bool {
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        case .authorized, .provisional: return true
        default: return false
        }
    }

    private static func category(for lower: DirectXVersion) -> UNNotificationCategory {
        let use = UNNotificationAction(identifier: Identifier.useAction, title: L("Use DirectX %lld", lower.rawValue))
        let notNow = UNNotificationAction(identifier: Identifier.notNowAction, title: L("Not now"))
        return UNNotificationCategory(identifier: Identifier.categoryPrefix + String(lower.rawValue),
                                      actions: [use, notNow], intentIdentifiers: [])
    }

    // MARK: UNUserNotificationCenterDelegate

    /// Show the banner even while Gluon is in front.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        done([.banner, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler done: @escaping () -> Void
    ) {
        let appId = response.notification.request.content.userInfo[Identifier.appIdKey] as? String
        let action = response.actionIdentifier
        Task { @MainActor in
            if let appId {
                switch action {
                case Identifier.useAction: onAnswer?(appId, .use)
                case Identifier.notNowAction: onAnswer?(appId, .notNow)
                case UNNotificationDefaultActionIdentifier: onAnswer?(appId, .open)
                default: break
                }
            }
            done()
        }
    }
}
