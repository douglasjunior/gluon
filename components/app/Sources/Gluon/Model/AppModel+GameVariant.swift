import Foundation
import GluonCore
import GluonKit

/// The runtime each game runs on: the per-game choice on Home, and the games the launcher stopped because their
/// runtime is missing (ADR 0057).
extension AppModel {
    /// The runtime the launcher picks for the game now: its own choice, else what `defaultVariant(of:)` names.
    func effectiveVariant(of appId: String) -> WineVariant {
        VariantResolver.effective(appId: appId, game: gameStates[appId] ?? GameState(), settings: settings,
                                 macOS: macOS)
    }

    /// The runtime the game follows when it has no choice of its own: its quirk, else the default chosen at setup,
    /// else one that has what the launcher found the game requires.
    func defaultVariant(of appId: String) -> WineVariant {
        VariantResolver.defaultFor(appId: appId, requirement: requirement(of: appId), settings: settings, macOS: macOS)
    }

    /// What the game requires of its runtime, as the launcher takes it when it has no command line of the game.
    func requirement(of appId: String) -> RuntimeRequirement {
        VariantResolver.requirement(appId: appId, game: gameStates[appId] ?? GameState())
    }

    /// The user may pick the runtime for the game: this Mac runs it and it has what the game requires.
    func canChoose(_ variant: WineVariant, appId: String) -> Bool {
        variant.runs(requiring: requirement(of: appId), on: macOS)
    }

    /// The one way to change a game's runtime: the Home picker and the offer after a failed run both come here.
    /// `VariantChangeDecision` says whether it is saved at once or confirmed first.
    func requestVariant(_ variant: WineVariant?, appId: String, gameName: String) {
        let change = VariantChange(appId: appId, gameName: gameName, variant: variant)
        switch VariantChangeDecision.decide(requested: variant, current: gameStates[appId]?.variant,
                                            target: variant ?? defaultVariant(of: appId),
                                            effective: effectiveVariant(of: appId),
                                            allowed: variant.map { canChoose($0, appId: appId) } ?? true) {
        case .ignore: break
        case .apply: confirmVariantChange(change)
        case .confirm: presented = .variantChange(change)
        }
    }

    /// Saves the choice and downloads its runtime when it is not installed.
    func confirmVariantChange(_ change: VariantChange) {
        if presented == .variantChange(change) { presented = nil }
        if dryRun {
            gameStates[change.appId, default: GameState()].chooseVariant(change.variant)
        } else {
            do { try gameStore.setVariant(change.variant, appId: change.appId) } catch {
                add("Could not save the runtime choice: \(error)")
            }
            refreshGameStates()
        }
        let variant = change.variant ?? defaultVariant(of: change.appId)
        if !isInstalled(variant) { Task { await downloadRuntime(variant) } }
    }

    // MARK: Runtimes the launcher asked for

    /// The missing runtimes the launcher stopped games for (`PendingRuntime.cards`).
    var pendingRuntimes: [PendingRuntime] { PendingRuntime.cards(for: gameStates) }

    /// The names of the games a card waits for: Steam's, else the app id.
    func gameNames(_ pending: PendingRuntime) -> [String] {
        let names = Dictionary(games.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        return pending.appIds.map { names[$0] ?? L("Game %@", $0) }
    }

    /// Downloads the runtime; `downloadRuntime` clears the request once it is installed.
    func acceptPendingRuntime(_ variant: WineVariant) {
        if isInstalled(variant) {
            clearPendingRuntime(variant)
        } else {
            Task { await downloadRuntime(variant) }
        }
    }

    func dismissPendingRuntime(_ variant: WineVariant) { clearPendingRuntime(variant) }

    /// Every game that waited for this runtime stops waiting.
    func clearPendingRuntime(_ variant: WineVariant) {
        guard gameStates.values.contains(where: { $0.pendingRuntime?.variant == variant }) else { return }
        if dryRun {
            for (appId, state) in gameStates where state.pendingRuntime?.variant == variant {
                gameStates[appId]?.pendingRuntime = nil
            }
            return
        }
        do { try gameStore.clearPendingRuntime(variant) } catch { add("Could not save the answer: \(error)") }
        refreshGameStates()
    }
}
