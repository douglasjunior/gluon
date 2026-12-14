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
    /// else one with DirectX 12 when the launcher found the game needs it.
    func defaultVariant(of appId: String) -> WineVariant {
        VariantResolver.defaultFor(appId: appId, needsD3D12: needsD3D12(appId), settings: settings, macOS: macOS)
    }

    /// The launcher took the game for one that needs DirectX 12 the last time it started it.
    func needsD3D12(_ appId: String) -> Bool { gameStates[appId]?.needsD3D12 ?? false }

    /// The user may pick the runtime for the game: this Mac runs it and it has DirectX 12 when the game needs it.
    func canChoose(_ variant: WineVariant, appId: String) -> Bool {
        variant.runs(needingD3D12: needsD3D12(appId), on: macOS)
    }

    /// Asks first when the runtime would change, since each runtime keeps its own copy of the game's Windows files.
    /// The one way to change a game's runtime: the Home picker and the offer after a failed run both come here.
    func requestVariant(_ variant: WineVariant?, appId: String, gameName: String) {
        guard variant != gameStates[appId]?.variant,
              variant.map({ canChoose($0, appId: appId) }) ?? true else { return }
        let change = VariantChange(appId: appId, gameName: gameName, variant: variant)
        if (variant ?? defaultVariant(of: appId)) == effectiveVariant(of: appId) {
            confirmVariantChange(change)
        } else {
            presented = .variantChange(change)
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

    /// The missing runtimes the launcher stopped games for, with the names of those games.
    var pendingRuntimes: [PendingRuntime] {
        let names = Dictionary(games.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        var byVariant: [WineVariant: [String]] = [:]
        for (appId, state) in gameStates.sorted(by: { $0.key < $1.key }) {
            // A request for DirectX 12 is the offer's dialog, not a card.
            guard let request = state.pendingRuntime, request.reason == .variantChosen else { continue }
            byVariant[request.variant, default: []].append(names[appId] ?? L("Game %@", appId))
        }
        return WineVariant.allCases.compactMap { variant in
            byVariant[variant].map { PendingRuntime(variant: variant, gameNames: $0) }
        }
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
