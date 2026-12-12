import GluonCore

/// The words of the offer, in the notification and in the window.
extension DirectXOffer {
    var message: String {
        L("%@ closed with an error in DirectX %lld. It also supports DirectX %lld.",
          gameName, failed.rawValue, lower.rawValue)
    }

    var useTitle: String { L("Use DirectX %lld", lower.rawValue) }

    var notNowTitle: String { L("Not now") }
}
