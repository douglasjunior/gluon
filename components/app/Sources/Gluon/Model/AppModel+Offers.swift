import GluonCore

/// The queue of dialogs about games (`GameOffer`): one at a time, the oldest first.
extension AppModel {
    func closeOffer(_ offer: GameOffer) {
        offerQueue.removeAll { $0.key == offer.key }
        if presented == offer.presented { presented = nil }
        showNextOffer()
    }

    func queueOffer(_ offer: GameOffer) {
        if !offerQueue.contains(where: { $0.key == offer.key }) { offerQueue.append(offer) }
        showNextOffer()
    }

    /// Puts the oldest waiting offer in a dialog once no other dialog is open.
    func showNextOffer() {
        guard presented == nil, let next = offerQueue.first else { return }
        presented = next.presented
    }
}
