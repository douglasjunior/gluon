import Foundation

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
