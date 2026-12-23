import Foundation
import GluonCore
import GluonKit

#if DEBUG
/// Home in each state it can show.
extension SnapshotScenes {
    static let homeScenes: [SnapshotScene] = [
        ("09-home", { withGames($0); $0.route = .home }),
        ("09b-home-try-out", {
            withGames($0)
            $0.state.steamMode = .compatibility
            $0.state.defaultForWindowsGames = false
            $0.route = .home
        }),
        ("10-home-dx12-postponed", {
            withGames($0)
            $0.gptkImported = false
            $0.state.gptkPostponed = true
            $0.route = .home
        }),
        ("10b-home-needs-setup", { withGames($0); $0.gptkImported = false; $0.route = .home }),
        ("10c-home-empty", { withGames($0); $0.games = []; $0.route = .home }),
        ("10d-home-steam-missing", {
            withGames($0)
            $0.steamInstalls = []
            $0.selectedSteam = nil
            $0.state.steamAppPath = nil
            $0.route = .home
        }),
        ("09m-report-game", { withGames($0); $0.route = .home; $0.presented = .reportProblem }),
        ("09n-report-gluon", { $0.route = .home; $0.presented = .reportProblem }),
        ("11-settings", { withGames($0); $0.route = .home; $0.presented = .settings }),
        ("11b-settings-options-off", {
            withGames($0)
            $0.settings.overlayShim = false
            $0.settings.msync = false
            $0.settings.verboseLogging = true
            $0.settings.performanceHud = true
            $0.route = .home
            $0.presented = .settings
        }),
        ("09g-home-lower-directx", { withLowerDirectXGames($0); $0.route = .home }),
        ("09d-home-try-out-steam-updated", {
            withGames($0)
            $0.state.steamMode = .compatibility
            $0.tryOutAvailable = false
            $0.route = .home
        }),
        ("09c-home-default-off", { withGames($0); $0.state.defaultForWindowsGames = false; $0.route = .home }),
        ("09e-home-default-pending", {
            withGames($0)
            $0.state.defaultForWindowsGames = true
            $0.configDefault = false
            $0.steamRunning = true
            $0.route = .home
        }),
        ("09l-home-set-up-again", {
            withGames($0)
            $0.needsSetupAgain = true
            $0.route = .home
        }),
        ("09f-home-steam-compat-warning", {
            withGames($0)
            let status = SteamCompatibilityStatus(
                steamBuild: .untested(reference: "1000000000"),
                features: [.terminateFallback: EnablerFeatureStatus(
                    feature: .terminateFallback, state: .failed,
                    detail: "anchor not found")],
                missingInterfaces: [MissingInterfaceReport(appID: "1", interfaceName: "SteamUtils099")]
            )
            $0.steamCompatibilityNotice = SteamCompatibilityNotice.make(status: status, games: $0.games)
            $0.route = .home
        }),
        // Every optional card at once: the left column scrolls between the title and the main actions.
        ("09k-home-crowded", {
            withGames($0)
            $0.state.steamMode = .compatibility
            $0.state.defaultForWindowsGames = true
            $0.configDefault = false
            $0.steamRunning = true
            let status = SteamCompatibilityStatus(
                steamBuild: .untested(reference: "1000000000"),
                features: [.cegExtract: EnablerFeatureStatus(feature: .cegExtract, state: .failed,
                                                             detail: "anchor not found")],
                missingInterfaces: []
            )
            $0.steamCompatibilityNotice = SteamCompatibilityNotice.make(status: status, games: $0.games)
            $0.route = .home
        }),
    ]
}
#endif
