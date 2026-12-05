import SwiftUI
import GluonCore

/// The single view model of the app. State lives here; the behavior is split by screen into the `AppModel+*.swift`
/// extensions. Everything that touches Steam goes through `steam` (`SteamControlling`) or `SteamSetup` in GluonCore.
@MainActor
final class AppModel: ObservableObject {
    /// Log lines kept for "Show details": when the cap is reached the oldest block is dropped.
    private static let maxLogLines = 400
    private static let droppedLogLines = 100

    let paths = Paths()
    let log = AppLog()
    let runtime: URL? = Paths.runtimeDir()
    let dryRun: Bool = CommandLine.arguments.contains("--dry-run")
        || ProcessInfo.processInfo.environment["GLUON_DRY_RUN"] == "1"
    let steam: SteamControlling

    // MARK: Navigation and persisted state

    @Published var route: Route = .welcome
    @Published var state = SetupState()
    @Published var settings = AppSettings()

    // MARK: Check your Mac

    @Published var checks: [CheckItem] = []
    @Published var steamInstalls: [SteamInstall] = []
    @Published var selectedSteam: String?
    @Published var steamPicked = false
    @Published var rosettaBusy = false

    // MARK: DirectX 12

    @Published var gptkImported = false
    @Published var gptkSource: String?
    @Published var gptkBusy = false
    @Published var gptkError: String?
    @Published var gptkFound: URL?

    // MARK: Connect / preview

    @Published var choice: Choice = .install
    @Published var setDefault = false
    @Published var previewMode: JobKind = .install
    @Published var compatNote: String?
    /// Whether "try it without changing Steam" can work with the Steam.app on this Mac (nil until checked; treated as
    /// yes).
    @Published var tryOutAvailable: Bool?

    // MARK: Progress

    @Published var tasks: [TaskRow] = []
    @Published var logLines: [String] = []
    @Published var showDetails = false
    @Published var failed = false
    @Published var jobTitle = ""

    // MARK: Overlays

    @Published var showSettings = false
    @Published var showSteamChoice = false
    /// Set while the "Steam is open, quit it?" dialog is up; `confirmSteamClosed` stores what to do after "Quit".
    @Published var quitPrompt: QuitPrompt?
    @Published var showPostpone = false
    @Published var showCancel = false
    @Published var showRemoveConfirm = false
    @Published var showDirectXDetails = false
    @Published var showPreviewDetails = false
    @Published var showAppManagement = false
    @Published var moveNeeded = AppLocation.isUnstable()
    @Published var moveFailed = false

    // MARK: Home

    /// True while the "Use Gluon for all Windows games" change is being applied (the toggle is disabled meanwhile).
    @Published var defaultBusy = false
    @Published var defaultNote: String?
    @Published var games: [GameEntry] = []
    @Published var steamRunning = false
    /// Whether config.vdf currently makes Gluon the global default (`nil`: no config.vdf). Compared with the saved
    /// choice.
    @Published var configDefault: Bool?
    /// True once the search for Steam has finished, so "Steam not found" is never shown while still looking.
    @Published var steamChecked = false

    // State of the `AppModel+*` extensions (stored properties cannot live in extensions).
    var job: Task<Void, Never>?
    var afterQuitConfirm: (() -> Void)?

    init(steam: SteamControlling = LiveSteamControl()) {
        self.steam = steam
    }

    // MARK: Derived state

    var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
    }

    /// The Steam.app the user picked, or the first one found.
    var steamPath: String? { selectedSteam ?? SteamLocator.found(steamInstalls).first?.path }

    /// `steamPath`, falling back to the one saved by an earlier setup.
    var knownSteamApp: String? { steamPath ?? state.steamAppPath }

    var steamAvailable: Bool {
        if steamPath != nil { return true }
        if let saved = state.steamAppPath { return FileManager.default.fileExists(atPath: saved) }
        return false
    }

    var modalOpen: Bool {
        showSettings || showSteamChoice || quitPrompt != nil || showPostpone || showCancel || showRemoveConfirm
            || showAppManagement
    }

    var requiredOK: Bool {
        checks.count == CheckItem.ID.allCases.count && checks.allSatisfy { !$0.required || $0.status == .ok }
    }

    // MARK: Lifecycle and navigation

    func bootstrap() {
        state = SetupState.load(paths)
        settings = AppSettings.load(paths)
        setDefault = state.defaultForWindowsGames
        gptkImported = runtime.map { GptkImporter(runtime: $0, paths: paths).isImported() } ?? false
        route = state.setupComplete ? .home : .welcome
        if route == .home { refreshHome() }
        Task {
            steamInstalls = await SteamLocator.locate(home: paths.home)
            steamChecked = true
            await refreshTryOut()
        }
    }

    func go(_ destination: Route) {
        withAnimation(.easeInOut(duration: 0.15)) { route = destination }
        switch destination {
        case .check: runChecks()
        case .directx: gptkFound = GptkImporter.findDownloaded(in: paths.downloads)
        case .connect: Task { await refreshTryOut() }
        default: break
        }
    }

    func add(_ line: String) {
        log.add(line)
        logLines.append(line)
        if logLines.count > Self.maxLogLines { logLines.removeFirst(Self.droppedLogLines) }
    }

    /// A log sink for callbacks that run off the main actor.
    func logSink() -> @Sendable (String) -> Void {
        { [weak self] line in Task { @MainActor in self?.add(line) } }
    }

    func makeSetup(runtime: URL, app: String, dryRun: Bool = false) -> SteamSetup {
        SteamSetup(runtime: runtime, paths: paths, steamApp: app, dryRun: dryRun)
    }

    // MARK: Settings and app lifecycle

    func saveSettings() { try? settings.save(paths) }

    func moveToApplications() {
        Task {
            if await AppLocation.moveToApplications() { NSApp.terminate(nil) } else { moveFailed = true }
        }
    }

}
