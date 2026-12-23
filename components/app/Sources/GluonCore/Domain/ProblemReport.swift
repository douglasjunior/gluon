import Foundation
import GluonKit

/// A report the user is about to write on GitHub: which issue form it opens and what Gluon already fills in.
/// The form names, field ids and dropdown options are those of `.github/ISSUE_TEMPLATE`.
public struct ProblemReport: Equatable {
    public enum Subject: Equatable {
        case game(name: String, appId: String, runtime: WineVariant)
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

    /// The runtime's option in the form's "runs with" dropdown.
    func option(for runtime: WineVariant) -> String {
        switch (runtime, language) {
        case (.cx, _): return "Rosetta (x86)"
        case (.arm64, .english): return "ARM native (FEX)"
        case (.arm64, .portuguese): return "ARM nativo (FEX)"
        }
    }

    /// The filled-in form; `newIssue` is the repository's new issue page.
    public func url(newIssue: URL) -> URL {
        var fields = [("template", form), ("gluon", gluonVersion), ("mac", mac), ("macos", macOS)]
        if let steamVersion { fields.append(("steam", steamVersion)) }
        if case let .game(name, appId, runtime) = subject {
            // GitHub selects a dropdown's option only when the value is in double quotes (measured, not documented).
            fields += [("game", "\(name) (\(appId))"), ("runtime", "\"\(option(for: runtime))\"")]
        }
        // Not `URLQueryItem`: it leaves "+" as it is, and GitHub reads that as a space.
        let query = fields.map { "\($0.0)=\(Self.encoded($0.1))" }.joined(separator: "&")
        return URL(string: "\(newIssue.absoluteString)?\(query)") ?? newIssue
    }

    private static func encoded(_ value: String) -> String {
        // Characters outside ASCII are encoded too, whatever the set says.
        value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
    }
}
