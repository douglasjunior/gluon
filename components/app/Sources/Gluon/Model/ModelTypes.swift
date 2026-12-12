import Foundation
import GluonCore

/// The screens of the wizard and the Home screen.
enum Route {
    case welcome, check, directx, connect, preview, progress, home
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
    /// A game closed with an error and has a lower DirectX path to offer (shown when notifications are not allowed).
    case directXOffer(DirectXOffer)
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
