import GluonKit
import XCTest
@testable import GluonCore

final class ProblemReportTests: XCTestCase {
    private let newIssue = URL(string: "https://github.com/o/r/issues/new")!

    private func report(_ subject: ProblemReport.Subject, _ language: ProblemReport.Language) -> ProblemReport {
        ProblemReport(subject: subject, language: language, gluonVersion: "1.2.3", mac: "Mac16,8, Apple M4 Pro, 24 GB",
                      macOS: "macOS 15.4.0", steamVersion: "1797911173")
    }

    private func fields(_ report: ProblemReport) -> [String: String] {
        let items = URLComponents(url: report.url(newIssue: newIssue), resolvingAgainstBaseURL: false)?.queryItems
        return Dictionary(uniqueKeysWithValues: (items ?? []).map { ($0.name, $0.value ?? "") })
    }

    func testGameReportFillsInTheGame() {
        let game = ProblemReport.Subject.game(name: "Tom & Jerry: #1", appId: "42", runtime: .cx)
        XCTAssertEqual(fields(report(game, .portuguese)), [
            "template": "3-game-pt-BR.yml", "gluon": "1.2.3", "mac": "Mac16,8, Apple M4 Pro, 24 GB",
            "macos": "macOS 15.4.0", "steam": "1797911173", "game": "Tom & Jerry: #1 (42)", "runtime": "\"Rosetta (x86)\""
        ])
    }

    func testReportAboutGluonNamesNoGame() {
        let fields = fields(report(.app, .english))
        XCTAssertEqual(fields["template"], "2-app-en.yml")
        XCTAssertNil(fields["game"])
        XCTAssertNil(fields["runtime"])
    }

    func testUnknownSteamVersionIsLeftToTheUser() {
        var report = report(.app, .english)
        report.steamVersion = nil
        XCTAssertNil(fields(report)["steam"])
    }

    func testLanguageFollowsTheAppAndFallsBackToEnglish() {
        XCTAssertEqual(ProblemReport.Language(localization: "pt-BR"), .portuguese)
        XCTAssertEqual(ProblemReport.Language(localization: "en"), .english)
        XCTAssertEqual(ProblemReport.Language(localization: nil), .english)
    }

    /// GitHub decodes a "+" in a query as a space.
    func testPlusInAGameNameIsEncoded() {
        let game = ProblemReport.Subject.game(name: "Guilty Gear +R", appId: "1", runtime: .cx)
        let url = report(game, .english).url(newIssue: newIssue).absoluteString
        XCTAssertTrue(url.contains("game=Guilty%20Gear%20%2BR%20%281%29"), url)
    }

    func testRuntimeIsQuotedForTheDropdown() {
        let url = report(.game(name: "G", appId: "1", runtime: .arm64), .portuguese).url(newIssue: newIssue)
        XCTAssertTrue(url.absoluteString.contains("runtime=%22ARM%20nativo%20%28FEX%29%22"), url.absoluteString)
    }

    func testAccentsInAGameNameAreEncoded() {
        let game = ProblemReport.Subject.game(name: "Pokémon", appId: "1", runtime: .cx)
        XCTAssertTrue(report(game, .english).url(newIssue: newIssue).absoluteString.contains("Pok%C3%A9mon"))
    }

    /// The form names, field ids and options the app fills in must exist in the repository's issue forms.
    func testFormsHaveWhatTheAppFillsIn() throws {
        for language in [ProblemReport.Language.english, .portuguese] {
            for runtime in WineVariant.allCases {
                let report = report(.game(name: "G", appId: "1", runtime: runtime), language)
                try assertFormHasFields(of: report)
                XCTAssertTrue(try form(report).contains("        - \"\(report.option(for: runtime))\"\n"), report.form)
            }
            try assertFormHasFields(of: report(.app, language))
        }
    }

    func testBothLanguagesAskTheSame() throws {
        for subject in [ProblemReport.Subject.game(name: "G", appId: "1", runtime: .cx), .app] {
            XCTAssertEqual(try structure(report(subject, .english)), try structure(report(subject, .portuguese)))
        }
    }

    private func assertFormHasFields(of report: ProblemReport) throws {
        let form = try form(report)
        for id in fields(report).keys where id != "template" {
            XCTAssertTrue(form.contains("    id: \(id)\n"), "\(report.form) has no field \(id)")
        }
    }

    private func form(_ report: ProblemReport) throws -> String {
        let root = (0 ..< 6).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent(".github/ISSUE_TEMPLATE/\(report.form)"),
                          encoding: .utf8)
    }

    /// The form's lines without its wording: labels, field types, ids, required flags and one line per option.
    private func structure(_ report: ProblemReport) throws -> [String] {
        try form(report).split(separator: "\n").compactMap { line in
            if line.hasPrefix("        - ") { return "option" }
            let kept = ["labels:", "  - type:", "    id:", "      required:"]
            return kept.contains { line.hasPrefix($0) } ? String(line) : nil
        }
    }
}
