import Foundation
import GluonCore
import GluonKit

/// The screens of the wizard and the Home screen.
enum Route {
    case welcome, variant, check, directx, connect, preview, progress, home
}

/// How the user wants Gluon connected to Steam.
enum Choice {
    case install, compat
}

/// Which "Steam is open" confirmation is showing (different wording; both end in the same quit flow).
enum QuitPrompt {
    case install, openSteam
}

/// The dialogs and sheets that can cover the current screen.
enum Presented: Equatable {
    case settings
    case steamChoice
    /// "Steam is open, quit it?"; `confirmSteamClosed` stores what to do after "Quit".
    case quitPrompt(QuitPrompt)
    case postpone
    case cancel
    case removeConfirm
    case appManagement
    /// A game closed with an error and a remedy is on offer: its lower DirectX path or the other runtime.
    case runSuggestion(RunSuggestionOffer)
    /// A game stopped because it needs DirectX 12 and the runtime that has it is not installed.
    case runtimeOffer(RuntimeOffer)
    /// What the user has to do themselves for a game to work (`TipsDialogMode` says which tips and why).
    case gameTips(TipsOffer, TipsDialogMode)
    /// "Switch how this game runs?", before a game's runtime changes.
    case variantChange(VariantChange)
    /// A program of a game's Windows cannot open until the runtime the game runs on is downloaded.
    case programNeedsRuntime(ProgramRuntimeOffer)
    /// A program did not open (`ProgramFailure`).
    case programFailed(ProgramFailure)
    /// "Reset this game's Windows?", before its prefix goes to the Trash.
    case resetGame(GameReset)
    /// How to report a problem: the log to attach and the GitHub form.
    case reportProblem
}

/// A request to reset a game's Windows, waiting for the user's confirmation.
struct GameReset: Equatable {
    var appId: String
    var gameName: String
}

/// Why the tips dialog is open.
enum TipsDialogMode {
    /// The game's start left tips pending: they can be dismissed for good.
    case beforePlaying
    /// Every tip of the game, opened from its card, only to read.
    case reference
}

/// The download that opening a program of a game's Windows waits for. Not a `RuntimeOffer`: the game requires nothing
/// here and no request of the launcher waits in its file, so there is no reason to give and nothing to decline.
struct ProgramRuntimeOffer: Equatable {
    var gameName: String
    var variant: WineVariant
}

/// A game's runtime choice waiting for the user's confirmation; `variant` nil goes back to the default.
struct VariantChange: Equatable {
    var appId: String
    var gameName: String
    var variant: WineVariant?
}

enum TaskStatus {
    case waiting, running, done, failed
}

/// One row of the progress screen.
struct TaskRow: Identifiable {
    var id: String
    var title: String
    var detail: String
    var status: TaskStatus = .waiting
    var seconds: Int?
    var started: Date?
}

extension Array where Element == TaskRow {
    mutating func begin(_ id: String, _ detail: String, now: Date = Date()) {
        guard let index = firstIndex(where: { $0.id == id }) else { return }
        self[index].status = .running
        self[index].detail = detail
        self[index].started = now
    }

    /// New detail for a running row (download progress).
    mutating func update(_ id: String, _ detail: String) {
        guard let index = firstIndex(where: { $0.id == id }), self[index].status == .running else { return }
        self[index].detail = detail
    }

    mutating func finish(_ id: String, _ detail: String, now: Date = Date()) {
        guard let index = firstIndex(where: { $0.id == id }), self[index].status != .done else { return }
        self[index].status = .done
        self[index].detail = detail
        self[index].seconds = Int(now.timeIntervalSince(self[index].started ?? now))
    }

    /// Marks the row failed; returns whether the row exists.
    @discardableResult
    mutating func fail(_ id: String, _ detail: String) -> Bool {
        guard let index = firstIndex(where: { $0.id == id }) else { return false }
        self[index].status = .failed
        self[index].detail = detail
        return true
    }
}

/// The DirectX 12 screen's import of the Game Porting Toolkit.
struct GptkImportState {
    /// A toolkit disk image found in Downloads, offered for import.
    var found: URL?
    var busy = false
    var error: String?
    /// The file the toolkit was imported from.
    var source: String?
}

/// The progress screen of an install, restore or uninstall.
struct ProgressState {
    var title = ""
    var rows: [TaskRow] = []
    var failed = false
}

/// A job to run, with what it needs: a setup carries the runtime it gets first.
enum JobRequest {
    case install(WineVariant), tryOut(WineVariant), restore, uninstall

    /// Nil for a setup without a runtime choice, which Continue does not allow.
    init?(kind: JobKind, variant: WineVariant?) {
        switch (kind, variant) {
        case (.install, let variant?): self = .install(variant)
        case (.tryOut, let variant?): self = .tryOut(variant)
        case (.install, nil), (.tryOut, nil): return nil
        case (.restore, _): self = .restore
        case (.uninstall, _): self = .uninstall
        }
    }

    var kind: JobKind {
        switch self {
        case .install: return .install
        case .tryOut: return .tryOut
        case .restore: return .restore
        case .uninstall: return .uninstall
        }
    }

    /// The runtime a setup gets; nil for the removals.
    var variant: WineVariant? {
        switch self {
        case .install(let variant), .tryOut(let variant): return variant
        case .restore, .uninstall: return nil
        }
    }
}
