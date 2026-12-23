import GluonCore

extension GameOffer {
    /// The dialog that shows the offer.
    var presented: Presented {
        switch self {
        case .suggestion(let offer): return .runSuggestion(offer)
        case .runtime(let offer): return .runtimeOffer(offer)
        case .tips(let offer): return .gameTips(offer, .beforePlaying)
        case .programFailed(let failure): return .programFailed(failure)
        }
    }
}
