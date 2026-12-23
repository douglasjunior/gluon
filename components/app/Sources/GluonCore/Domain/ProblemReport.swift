import Foundation

/// A report the user is about to write on GitHub: which issue form it opens and what Gluon already fills in.
/// The form names and field ids are those of `.github/ISSUE_TEMPLATE`.
public struct ProblemReport: Equatable {
    public enum Subject: Equatable {
        /// `runtime` is the runtime's name as the form lists it.
        case game(name: String, appId: String, runtime: String)
        /// Gluon itself: setup, its window, updates.
        case app
    }

    /// The languages the forms exist in.
    public enum Language: Equatable {
        case english, portuguese

        /// `localization` is the one the app shows, such as `pt-BR`.
        public init(localization: String?) {
            self = localization?.hasPrefix("pt") == true ? .portuguese : .english
        }
    }

    public var subject: Subject
    public var language: Language
    public var gluonVersion: String
    public var mac: String
    public var macOS: String
    /// Nil when Gluon could not find it; the form then says where to look.
    public var steamVersion: String?

    public init(subject: Subject, language: Language, gluonVersion: String, mac: String, macOS: String,
                steamVersion: String?) {
        self.subject = subject
        self.language = language
        self.gluonVersion = gluonVersion
        self.mac = mac
        self.macOS = macOS
        self.steamVersion = steamVersion
    }

    /// The form's file name in `.github/ISSUE_TEMPLATE`.
    public var form: String {
        switch (subject, language) {
        case (.game, .english): return "1-game-en.yml"
        case (.app, .english): return "2-app-en.yml"
        case (.game, .portuguese): return "3-game-pt-BR.yml"
        case (.app, .portuguese): return "4-app-pt-BR.yml"
        }
    }

    /// The filled-in form; `newIssue` is the repository's new issue page.
    public func url(newIssue: URL) -> URL {
        var fields = [("template", form), ("gluon", gluonVersion), ("mac", mac), ("macos", macOS)]
        if let steamVersion { fields.append(("steam", steamVersion)) }
        if case let .game(name, appId, runtime) = subject {
            fields += [("game", "\(name) (\(appId))"), ("runtime", runtime)]
        }
        return newIssue.appending(queryItems: fields.map { URLQueryItem(name: $0.0, value: $0.1) })
    }
}
