import SwiftUI
import GluonCore
import GluonKit

/// The single view model of the app. State lives here; the behavior is split by screen into the `AppModel+*.swift`
/// extensions. Everything that touches Steam goes through `SteamControl` or `SteamSetup` in GluonCore.
@MainActor
final class AppModel: ObservableObject {
    /// Log lines kept for "Show details": when the cap is reached the oldest block is dropped.
    private static let maxLogLines = 400
    private static let droppedLogLines = 100

    let paths = Paths()
    let log = AppLog()
    /// The tool setup installs; nil in a copy of Gluon.app that holds none, which then cannot install (`SteamSetup`).
    let toolSource: URL? = Paths.bundledTool()
    let dryRun: Bool = CommandLine.arguments.contains("--dry-run") || AppEnvKey.isDryRun()

    // MARK: Navigation and persisted state

    @Published var route: Route = .welcome {
        didSet {
            watchGameFiles(route == .home)
            if route == .home { settingUpAgain = false }
        }
    }
    @Published var state = SetupState()
    @Published var settings = GluonSettings()

    // MARK: Runtimes

    /// The verified runtime catalog (`RuntimeCatalogLoader`): fetched at launch and on "Check for updates", else the
    /// cached one; nil until one is at hand.
    @Published var catalog: RuntimeCatalog?
    /// Why the last load found no catalog; nil while a catalog is at hand or none was asked for yet.
    @Published var catalogFailure: CatalogFailure?
    @Published var catalogRefreshing = false
    /// The Apple team downloaded runtimes must be signed by (`RuntimeSignatureVerifier.appTeamID`); nil in a
    /// development copy signed ad hoc. Replaced in snapshot scenes.
    var runtimeSigningTeam = RuntimeSignatureVerifier.appTeamID()
    /// The runtime chosen in the setup wizard; it becomes `settings.defaultVariant` when the install finishes.
    /// Nil until the user picks one on a first install; Continue waits for it.
    @Published var setupVariant: WineVariant?
    /// The macOS this Mac runs, which decides the runtimes it can use; replaced in snapshot scenes.
    var macOS = SystemCheck.macOSVersion()
    @Published var runtimeStatus: [WineVariant: RuntimeStatus] = [:]
    @Published var runtimeSizes: [WineVariant: Int64] = [:]
    @Published var runtimeDownloads = RuntimeDownloads()

    // MARK: Check your Mac

    @Published var checks: [CheckItem] = []
    @Published var steamInstalls: [SteamInstall] = []
    @Published var selectedSteam: String?
    @Published var steamPicked = false
    @Published var rosettaBusy = false

    // MARK: DirectX 12

    /// Also shown on Home, so it is not part of the import screen's state.
    @Published var gptkImported = false
    @Published var gptkImport = GptkImportState()

    // MARK: Connect / preview

    @Published var choice: Choice = .install
    @Published var setDefault = SetupState().defaultForWindowsGames
    @Published var previewMode: JobKind = .install
    /// Whether "try it without changing Steam" can work with the Steam.app on this Mac (nil until checked; treated as
    /// yes).
    @Published var tryOutAvailable: Bool?

    // MARK: Setting up again (ADR 0077)

    /// What is installed is another build's: Home offers to set it up again.
    @Published var needsSetupAgain = false
    /// The wizard's runtime screen is open for that setup, which starts when the user continues.
    var settingUpAgain = false

    // MARK: Progress

    @Published var progress = ProgressState()
    @Published var logLines: [String] = []
    @Published var showDetails = false

    // MARK: Dialogs and disclosures

    /// The dialog or sheet in front of the screen, if any; only one is ever up.
    @Published var presented: Presented?
    /// The "details" disclosures of the DirectX 12 and preview screens.
    @Published var showDirectXDetails = false
    @Published var showPreviewDetails = false

    // MARK: Home

    /// True while the "Use Gluon for all Windows games" change is being applied (the toggle is disabled meanwhile).
    @Published var defaultBusy = false
    /// A problem with Steam or the default choice, shown on Home under the Steam controls.
    @Published var homeNote: String?
    @Published var games: [GameEntry] = []
    @Published var steamRunning = false
    /// Whether config.vdf currently makes Gluon the global default (`nil`: no config.vdf). Compared with the saved
    /// choice.
    @Published var configDefault: Bool?
    /// True once the search for Steam has finished, so "Steam not found" is never shown while still looking.
    @Published var steamChecked = false
    @Published var steamCompatibilityNotice: SteamCompatibilityNotice?
    /// The per-game files, for the games that ship more than one Direct3D generation (by Steam app id).
    @Published var gameStates: [String: GameState] = [:]
    /// The games that have a Windows (a prefix), by Steam app id (`AppModel+Programs`).
    @Published var gamesWithPrefix: Set<String> = []
    /// The programs each of those Windows lists, by Steam app id; empty until its first scan ends.
    @Published var programs: [String: [PrefixProgram]] = [:]
    /// The scan of `programs` under way; a newer one cancels it, so an older result never replaces a newer one.
    var programScan: Task<Void, Never>?
    /// The games with a program Gluon opened that has not ended yet: one at a time per game, because two launchers
    /// starting together would set the same prefix up twice and truncate the same log (`ProgramRun.logPath`).
    @Published var gamesWithProgramRunning: Set<String> = []
    /// Offers that wait for the open dialog to close, oldest first.
    @Published var offerQueue: [GameOffer] = []

    // State of the `AppModel+*` extensions (stored properties cannot live in extensions).
    var job: Task<Void, Never>?
    var runtimeTasks: [WineVariant: Task<Bool, Never>] = [:]
    var catalogTask: Task<Void, Never>?
    lazy var suggestionPresenter = makeSuggestionPresenter()
    /// See `watchGameFiles`.
    var gameFilesWatcher: DirectoryWatcher?
    var afterQuitConfirm: (() -> Void)?

    // MARK: Derived state

    var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0-dev"
    }

    /// The Steam.app the user picked, or the first one found.
    var steamPath: String? { selectedSteam ?? SteamLocator.found(steamInstalls).first?.path }

    /// `steamPath`, falling back to the one saved by an earlier setup.
    var knownSteamApp: String? { steamPath ?? state.steamAppPath }

    var steamAvailable: Bool {
        if steamPath != nil { return true }
        if let saved = state.steamAppPath { return SteamLocator.exists(at: saved) }
        return false
    }

    var modalOpen: Bool { presented != nil }

    var requiredOK: Bool {
        checks.count == CheckItem.Kind.allCases.count && checks.allSatisfy { !$0.required || $0.status == .ok }
    }

    // MARK: Lifecycle and navigation

    func bootstrap() {
        state = SetupState.load(paths)
        settings = GluonSettings.load(paths)
        setDefault = state.defaultForWindowsGames
        setupVariant = settings.defaultVariant.flatMap { isSupported($0) ? $0 : nil }
        loadCachedCatalog()
        refreshRuntimes()
        Task { await refreshCatalog() }
        gptkImported = GptkImporter(paths: paths).isImported()
        route = state.setupComplete ? .home : .welcome
        if route == .home { syncHome() }
        startOffers()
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
        case .directx: gptkImport.found = GptkImporter.findDownloaded(in: paths.downloads)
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

    /// The setup steps for this Steam.app, in a dry run when the app is in one.
    func makeSetup(app: String) -> SteamSetup {
        SteamSetup(toolSource: toolSource, paths: paths, steamApp: app, dryRun: dryRun)
    }

    // MARK: Settings and app lifecycle

    func saveSettings() {
        guard !dryRun else { return }
        do { try settings.save(paths) } catch { add("Could not save the settings: \(error)") }
    }

    /// Saves the setup state, except in a dry run, which only shows what would happen.
    func saveState() {
        guard !dryRun else { return }
        do { try state.save(paths) } catch { add("Could not save the setup state: \(error)") }
    }
}
