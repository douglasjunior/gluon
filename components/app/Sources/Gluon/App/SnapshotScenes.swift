import SwiftUI
import GluonCore
import GluonKit

#if DEBUG
/// The model states `--snapshot` renders, one PNG per scene. Used to review every screen without clicking through.
@MainActor
enum SnapshotScenes {
    typealias SnapshotScene = (name: String, setup: (AppModel) -> Void)

    private static let steam = [SteamInstall(path: "/Applications/Steam.app", exists: true),
                                SteamInstall(path: "/Users/player/Applications/Steam.app", exists: false)]

    /// The baseline every scene starts from: Steam found, a runtime catalog, `cx` installed.
    static func prepare(_ model: AppModel) {
        model.steamChecked = true
        model.steamInstalls = steam
        model.selectedSteam = steam[0].path
        prepareRuntimes(model)
    }

    // MARK: Fixtures

    private static func check(_ id: CheckItem.Kind, _ status: CheckStatus, _ detail: String) -> CheckItem {
        CheckItem(id: id, status: status, detail: detail)
    }

    private static func checks(rosetta: CheckStatus = .needsAction) -> [CheckItem] {
        [check(.chip, .ok, L("This Mac has an Apple chip.")),
         check(.macos, .ok, L("macOS %@", "27.2")),
         check(.rosetta, rosetta,
               rosetta == .ok ? L("Installed.") : L("Not installed yet. Gluon needs it to run Windows games.")),
         check(.steam, .ok, L("Found at %@", "/Applications/Steam.app")),
         check(.space, .ok, L("%lld GB free (about %lld GB needed).", 182, 2))]
    }

    private static func failedChecks() -> [CheckItem] {
        [check(.chip, .failed,
               L("This Mac has an Intel chip. Gluon only works on Macs with an Apple chip (M1 or newer).")),
         check(.macos, .ok, L("macOS %@", "15.5")),
         check(.rosetta, .needsAction,
               L("The install did not finish. Press Install again and enter your Mac password when asked.")),
         check(.steam, .needsAction, L("Steam is not installed. Download it, install it, then press Check again.")),
         check(.space, .failed,
               L("Only %lld GB free. Gluon needs about %lld GB. Free up some space, then check again.", 1, 2))]
    }

    private static func runningChecks() -> [CheckItem] {
        [check(.chip, .ok, L("This Mac has an Apple chip.")),
         check(.macos, .ok, L("macOS %@", "27.2")),
         check(.rosetta, .checking, L("Checking…")),
         check(.steam, .checking, L("Checking…")),
         check(.space, .ok, L("%lld GB free (about %lld GB needed).", 182, 2))]
    }

    private static func installTasks(_ model: AppModel, failedAt: String? = nil, detail: String? = nil) {
        model.progress.title = L("Setting up Gluon")
        model.previewMode = .install
        model.progress.failed = failedAt != nil
        model.progress.rows = [
            TaskRow(id: "runtime", title: L("Get %@", WineVariant.cx.title), detail: L("Done"), status: .done,
                    seconds: 95),
            TaskRow(id: "quit", title: L("Quit Steam"), detail: L("Done"), status: .done, seconds: 4),
            TaskRow(id: "legacycompat", title: L("Get Steam's compatibility files"), detail: L("Done"), status: .done,
                    seconds: 2),
            TaskRow(id: "register", title: L("Connect Gluon to Steam"), detail: L("Done"), status: .done, seconds: 1),
            TaskRow(id: "enabler", title: L("Prepare the Steam app"),
                    detail: L("Preparing the Steam app. This can take a minute…"), status: .running, seconds: nil),
            TaskRow(id: "default", title: L("Use Gluon for Windows games"), detail: L("Windows-only games")),
            TaskRow(id: "reopen", title: L("Reopen Steam"), detail: L("Waiting"))]
        if let failedAt, let index = model.progress.rows.firstIndex(where: { $0.id == failedAt }) {
            model.progress.rows[index].status = .failed
            model.progress.rows[index].detail = detail ?? ""
        }
    }

    private static func restoreTasks(_ model: AppModel) {
        model.progress.title = L("Restoring Steam")
        model.previewMode = .restore
        model.progress.failed = false
        model.progress.rows = [
            TaskRow(id: "quit", title: L("Quit Steam"), detail: L("Done"), status: .done, seconds: 3),
            TaskRow(id: "remove", title: L("Remove Gluon from Steam"), detail: L("Undoing the changes…"),
                    status: .running),
            TaskRow(id: "reopen", title: L("Reopen Steam"), detail: L("Waiting"))]
    }

    private static func quitFailedTasks(_ model: AppModel) {
        installTasks(
            model,
            failedAt: "quit",
            detail: L("Steam is still open. Quit Steam yourself (Steam menu, then Quit), then press Try again.")
        )
        model.progress.rows[1].seconds = nil
        model.progress.rows[4].status = .waiting
        model.progress.rows[4].detail = L("Waiting")
    }

    static func withGames(_ model: AppModel) {
        let now = Date()
        model.state.steamMode = .installed
        model.state.defaultForWindowsGames = true
        model.state.lastCheck = now.addingTimeInterval(-3600 * 5)
        model.state.setupComplete = true
        model.gptkImported = true
        model.games = [
            GameEntry(id: "1", name: "Sample Game One", lastPlayed: now.addingTimeInterval(-3 * 86400),
                      sizeOnDisk: 2_100_000_000, isDefault: true),
            GameEntry(id: "2", name: "Sample Game Two With A Long Title That Keeps Going",
                      lastPlayed: now.addingTimeInterval(-9 * 86400), sizeOnDisk: 16_000_000_000, isDefault: true),
            GameEntry(id: "3", name: "Sample Game Three", lastPlayed: nil, sizeOnDisk: 700_000_000, isDefault: true)]
    }

    // MARK: Scenes

    static let all: [SnapshotScene] = wizardScenes + progressScenes + homeScenes + dialogScenes + runtimeScenes

    private static let wizardScenes: [SnapshotScene] = [
        ("01-welcome", { $0.route = .welcome }),
        ("02-check-needs-action", { $0.checks = checks(); $0.route = .check }),
        ("02b-check-all-ok", { $0.checks = checks(rosetta: .ok); $0.route = .check }),
        ("02c-check-errors", { $0.checks = failedChecks(); $0.route = .check }),
        ("02d-check-running", { $0.checks = runningChecks(); $0.route = .check }),
        ("03-directx-found", {
            $0.gptkImported = false
            $0.gptkImport.found = URL(fileURLWithPath: "/x/Game_Porting_Toolkit_4.0.dmg")
            $0.route = .directx
        }),
        ("03b-directx-empty", { $0.gptkImported = false; $0.route = .directx }),
        ("03c-directx-error", {
            $0.gptkImported = false
            $0.gptkImport.error = L(
                "That file is not the Game Porting Toolkit. Download it again from Apple's page, then drop it here."
            )
            $0.route = .directx
        }),
        ("03d-directx-busy", { $0.gptkImported = false; $0.gptkImport.busy = true; $0.route = .directx }),
        ("03e-directx-details", { $0.gptkImported = false; $0.showDirectXDetails = true; $0.route = .directx }),
        ("04-directx-ready", {
            $0.gptkImported = true
            $0.gptkImport.source = "Game_Porting_Toolkit_4.0.dmg"
            $0.route = .directx
        }),
        ("05-connect-install", { $0.choice = .install; $0.route = .connect }),
        ("05b-connect-try-out", {
            $0.choice = .compat
            $0.compatNote = L(
                "Gluon could not open Steam. Open Steam yourself, or go back and choose Install into Steam."
            )
            $0.route = .connect
        }),
        ("05e-connect-install-only", { $0.tryOutAvailable = false; $0.route = .connect }),
        ("05c-connect-steam-missing", { $0.steamInstalls = []; $0.selectedSteam = nil; $0.route = .connect }),
        ("05d-connect-app-management", { $0.presented = .appManagement; $0.route = .connect }),
        ("06-steam-choice", {
            $0.route = .connect
            $0.presented = .steamChoice
            $0.steamInstalls = steam + [SteamInstall(path: "/Volumes/Games/Steam.app", exists: true)]
        }),
        ("07-preview-install", { $0.previewMode = .install; $0.setDefault = true; $0.route = .preview }),
        ("07b-preview-install-details", {
            $0.previewMode = .install
            $0.setDefault = false
            $0.showPreviewDetails = true
            $0.route = .preview
        }),
        ("07c-preview-restore", { $0.previewMode = .restore; $0.route = .preview }),
        ("07d-preview-uninstall", { $0.previewMode = .uninstall; $0.route = .preview }),
    ]

    private static let progressScenes: [SnapshotScene] = [
        ("08-progress-running", { installTasks($0); $0.route = .progress }),
        ("08b-progress-failed", {
            installTasks(
                $0,
                failedAt: "enabler",
                detail: L("""
                Something went wrong. Press Try again. If it keeps happening, open Show details \
                and share the log in a bug report.
                """)
            )
            $0.route = .progress
        }),
        ("08c-progress-app-management", {
            installTasks($0, failedAt: "enabler", detail: L("Allow it in System Settings, then press Try again."))
            $0.presented = .appManagement
            $0.route = .progress
        }),
        ("08d-progress-quit-failed", { quitFailedTasks($0); $0.route = .progress }),
        ("08e-progress-restoring", { restoreTasks($0); $0.route = .progress }),
    ]

    private static let homeScenes: [SnapshotScene] = [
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
        ("09f-home-steam-compat-warning", {
            withGames($0)
            let status = SteamCompatibilityStatus(
                steamBuild: "1800000000",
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
                steamBuild: "1800000000",
                features: [.cegExtract: EnablerFeatureStatus(feature: .cegExtract, state: .failed,
                                                             detail: "anchor not found")],
                missingInterfaces: []
            )
            $0.steamCompatibilityNotice = SteamCompatibilityNotice.make(status: status, games: $0.games)
            $0.route = .home
        }),
    ]

    private static let dialogScenes: [SnapshotScene] = [
        ("12-quit-steam-confirm", {
            withGames($0)
            $0.previewMode = .install
            $0.route = .preview
            $0.presented = .quitPrompt(.install)
        }),
        ("13-postpone-confirm", { $0.gptkImported = false; $0.route = .directx; $0.presented = .postpone }),
        ("14-cancel-confirm", { installTasks($0); $0.route = .progress; $0.presented = .cancel }),
        ("15-restore-confirm", { $0.previewMode = .restore; $0.route = .preview; $0.presented = .removeConfirm }),
        ("15b-uninstall-confirm", { $0.previewMode = .uninstall; $0.route = .preview; $0.presented = .removeConfirm }),
        ("15c-directx-offer", {
            withLowerDirectXGames($0)
            $0.route = .home
            let name = "Sample Game Two With A Long Title That Keeps Going"
            $0.presented = .runSuggestion(RunSuggestionOffer(id: "2", gameName: name, suggestion: .lowerDirectX(.d3d9)))
        }),
    ]
}

extension SnapshotScenes {
    /// Sample Game One ships DirectX 9 and 10 and runs on the lower path; Game Two ships 9 and 11.
    static func withLowerDirectXGames(_ model: AppModel) {
        withGames(model)
        var first = GameState()
        first.directX = [.d3d9, .d3d10]
        first.useLowerDirectX = true
        var second = GameState()
        second.directX = [.d3d9, .d3d11]
        model.gameStates = ["1": first, "2": second]
    }
}
#endif
