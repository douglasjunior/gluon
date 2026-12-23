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
        let game = ProblemReport.Subject.game(name: "Tom & Jerry: #1", appId: "42", runtime: "Rosetta (x86)")
        XCTAssertEqual(fields(report(game, .portuguese)), [
            "template": "3-game-pt-BR.yml", "gluon": "1.2.3", "mac": "Mac16,8, Apple M4 Pro, 24 GB",
            "macos": "macOS 15.4.0", "steam": "1797911173", "game": "Tom & Jerry: #1 (42)", "runtime": "Rosetta (x86)"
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

    /// The form names and the ids the app fills in must exist in the repository's issue forms.
    func testFormsExistWithTheFilledFields() throws {
        let root = (0 ..< 6).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        let game = ProblemReport.Subject.game(name: "G", appId: "1", runtime: "R")
        for subject in [game, .app] {
            for language in [ProblemReport.Language.english, .portuguese] {
                let report = report(subject, language)
                let file = root.appendingPathComponent(".github/ISSUE_TEMPLATE/\(report.form)")
                let form = try String(contentsOf: file, encoding: .utf8)
                for id in fields(report).keys where id != "template" {
                    XCTAssertTrue(form.contains("    id: \(id)\n"), "\(report.form) has no field \(id)")
                }
            }
        }
    }
}
