import SwiftUI
import GluonCore

enum Route { case welcome, check, directx, connect, preview, progress, home }
enum Choice { case install, compat }
enum PreviewMode { case install, restore, uninstall }
enum TaskStatus { case waiting, running, done, failed }

struct TaskRow: Identifiable {
    var id: String
    var title: String
    var detail: String
    var status: TaskStatus = .waiting
    var seconds: Int?
    var started: Date?
}

@MainActor
final class AppModel: ObservableObject {
    let paths = Paths()
    let log = AppLog()
    let runtime: URL? = Paths.runtimeDir()
    let dryRun: Bool = CommandLine.arguments.contains("--dry-run") || ProcessInfo.processInfo.environment["GLUON_DRY_RUN"] == "1"

    @Published var route: Route = .welcome
    @Published var state = SetupState()
    @Published var settings = AppSettings()
    @Published var checks: [CheckItem] = []
    @Published var steamInstalls: [SteamInstall] = []
    @Published var selectedSteam: String?
    @Published var steamPicked = false
    @Published var rosettaBusy = false
    @Published var freeSpaceLabel: String?

    // DirectX 12
    @Published var gptkImported = false
    @Published var gptkSource: String?
    @Published var gptkBusy = false
    @Published var gptkError: String?
    @Published var gptkFound: URL?

    // Connect / preview
    @Published var choice: Choice = .install
    @Published var setDefault = false
    @Published var previewMode: PreviewMode = .install
    @Published var compatNote: String?
    /// Whether "try it without changing Steam" can work with the Steam.app on this Mac (nil until checked; treated as yes).
    @Published var tryOutAvailable: Bool?

    // Progress
    @Published var tasks: [TaskRow] = []
    @Published var logLines: [String] = []
    @Published var showDetails = false
    @Published var failed = false
    @Published var jobTitle = ""
    @Published var finishing = false

    // Overlays
    @Published var showSettings = false
    @Published var showSteamChoice = false
    /// Set while the "Steam is open, quit it?" dialog is up; `confirmSteamClosed` stores what to do after "Quit".
    @Published var quitPrompt: QuitPrompt?
    private var afterQuitConfirm: (() -> Void)?
    @Published var showPostpone = false
    @Published var showCancel = false
    @Published var showRemoveConfirm = false
    @Published var showDirectXDetails = false
    @Published var showPreviewDetails = false
    @Published var showAppManagement = false
    @Published var moveNeeded = AppLocation.isUnstable()
    @Published var moveFailed = false

    // Home
    /// True while the "Use Gluon for all Windows games" change is being applied (the toggle is disabled meanwhile).
    @Published var defaultBusy = false
    @Published var defaultNote: String?
    @Published var games: [GameEntry] = []
    @Published var steamRunning = false
    /// Whether config.vdf currently makes Gluon the global default (`nil`: no config.vdf). Compared with the saved choice.
    @Published var configDefault: Bool?
    /// True once the search for Steam has finished, so "Steam not found" is never shown while still looking.
    @Published var steamChecked = false

    private var job: Task<Void, Never>?
    var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0" }
    var steamPath: String? { selectedSteam ?? SteamLocator.found(steamInstalls).first?.path }
    var steamAvailable: Bool {
        if steamPath != nil { return true }
        if let p = state.steamAppPath { return FileManager.default.fileExists(atPath: p) }
        return false
    }
    var modalOpen: Bool { showSettings || showSteamChoice || quitPrompt != nil || showPostpone || showCancel || showRemoveConfirm || showAppManagement }
    var requiredOK: Bool { checks.count == 5 && checks.allSatisfy { !$0.required || $0.status == .ok } }

    func bootstrap() {
        state = SetupState.load(paths)
        settings = AppSettings.load(paths)
        setDefault = state.defaultForWindowsGames
        gptkImported = runtime.map { GptkImporter(runtime: $0, paths: paths).isImported() } ?? false
        route = state.setupComplete ? .home : .welcome
        if route == .home { refreshHome() }
        Task { steamInstalls = await SteamLocator.locate(home: paths.home); steamChecked = true; await refreshTryOut() }
    }

    /// Asks `SteamSetup.canTryOut` about the Steam.app Gluon would use. Without it the wizard offers only "Install into
    /// Steam", and a try-out Home (Steam has since updated itself) asks to install again.
    func refreshTryOut() async {
        guard let rt = runtime, let app = steamPath ?? state.steamAppPath else { tryOutAvailable = nil; return }
        let ok = await SteamSetup(runtime: rt, paths: paths, steamApp: app).canTryOut()
        tryOutAvailable = ok
        if !ok && choice == .compat { choice = .install }
    }
    /// Try-out Home whose Steam.app is stock again: Gluon is not injected any more, so it has to be installed.
    var tryOutBroken: Bool { state.steamMode == .compatibility && tryOutAvailable == false }

    /// Home's "Install into Steam": the normal install flow, starting at its preview.
    func installFromHome() { choice = .install; setDefault = state.defaultForWindowsGames; previewMode = .install; go(.preview) }

    func add(_ s: String) { log.add(s); logLines.append(s); if logLines.count > 400 { logLines.removeFirst(100) } }

    func go(_ r: Route) { withAnimation(.easeInOut(duration: 0.15)) { route = r }; if r == .check { runChecks() }
        if r == .directx { gptkFound = GptkImporter.findDownloaded(in: paths.downloads) }
        if r == .connect { Task { await refreshTryOut() } } }

    // MARK: Checks
    func runChecks() {
        let sc = SystemCheck(paths: paths)
        var c = sc.quick()
        c.insert(CheckItem(id: .rosetta, status: .checking, detail: L("Checking…")), at: 2)
        c.insert(CheckItem(id: .steam, status: .checking, detail: L("Checking…")), at: 3)
        checks = [c[0], c[1], c[2], c[3], c[4]]
        Task {
            let r = await sc.rosetta(); set(r)
            let (s, all) = await sc.steam(); steamInstalls = all; set(s)
            if let f = SteamLocator.found(all).first, selectedSteam == nil { selectedSteam = f.path }
            steamChecked = true; state.lastCheck = Date(); try? state.save(paths)
        }
    }
    private func set(_ item: CheckItem) { if let i = checks.firstIndex(where: { $0.id == item.id }) { checks[i] = item } }

    func installRosetta() {
        rosettaBusy = true
        Task {
            let ok = await Rosetta.install()
            rosettaBusy = false
            if !ok { add("Rosetta install failed or cancelled") }
            var item = await SystemCheck(paths: paths).rosetta()
            if !ok && item.status != .ok { item.detail = L("The install did not finish. Press Install again and enter your Mac password when asked.") }
            set(item)
        }
    }

    // MARK: DirectX 12
    func importGptk(_ url: URL) {
        guard let rt = runtime else { gptkError = L("Gluon's own files are missing. Download Gluon again and replace this copy."); return }
        gptkBusy = true; gptkError = nil
        Task {
            do {
                try await GptkImporter(runtime: rt, paths: paths).importDMG(url) { [weak self] l in Task { @MainActor in self?.add(l) } }
                gptkImported = true; gptkSource = url.lastPathComponent
                state.gptkPostponed = false; try? state.save(paths)
            } catch GptkError.notDiskImage {
                gptkError = L("That file is not the Game Porting Toolkit. Download it again from Apple's page, then drop it here.")
            } catch GptkError.notSignedByApple(let name) {
                add("GPTK: \(name) is not signed by Apple")
                gptkError = L("That file does not contain Apple's original toolkit, so Gluon did not import it. Download it again from Apple's page.")
            } catch {
                add("\(error)")
                gptkError = L("Gluon could not open that file. Download it again from Apple and try once more.")
            }
            gptkBusy = false
        }
    }
    func postponeGptk() { state.gptkPostponed = true; try? state.save(paths); showPostpone = false; go(.connect) }

    // MARK: Connect
    func continueFromConnect() {
        let found = SteamLocator.found(steamInstalls)
        if found.count > 1 && !steamPicked { showSteamChoice = true; return }
        if choice == .install { previewMode = .install; go(.preview) } else { openCompat() }
    }

    func openCompat() {
        guard steamPath != nil else { return }
        launchCompat(setDefault: setDefault) { [weak self] r in
            guard let self else { return }
            self.state.steamMode = .compatibility; self.state.steamAppPath = self.steamPath; self.state.setupComplete = true; self.state.defaultForWindowsGames = self.setDefault; try? self.state.save(self.paths)
            if !r.launched { self.compatNote = L("Gluon could not open Steam. Open Steam yourself, or go back and choose Install into Steam.") } else { self.route = .home; self.refreshHome() }
        }
    }

    // MARK: Closing Steam (shared by install, restore and the compat launch)
    /// Runs `action` once Steam is closed as far as the user is concerned: immediately when it is not running (or in dry-run),
    /// otherwise after the user confirms the dialog. The quitting itself (macOS quit event, wait, timeout) is `SteamControl.quit`.
    func confirmSteamClosed(_ prompt: QuitPrompt, then action: @escaping () -> Void) {
        Task {
            let running = await SteamControl.isRunning()
            if dryRun || !running { action(); return }
            afterQuitConfirm = action; quitPrompt = prompt
        }
    }
    func acceptQuitPrompt() { quitPrompt = nil; let a = afterQuitConfirm; afterQuitConfirm = nil; a?() }
    func cancelQuitPrompt() { quitPrompt = nil; afterQuitConfirm = nil }

    /// Registers Gluon (and, if asked, makes it the default), then opens Steam without modifying Steam.app.
    private func launchCompat(setDefault: Bool, done: @escaping @MainActor (CompatLaunchResult) -> Void) {
        guard let rt = runtime, let app = steamPath ?? state.steamAppPath else { return }
        confirmSteamClosed(.openSteam) { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                if !self.dryRun, !(await SteamControl.quit()) {
                    self.compatNote = L("Steam is still open. Quit Steam yourself (Steam menu, then Quit), then press Try again."); return
                }
                let r = await SteamSetup(runtime: rt, paths: self.paths, steamApp: app, dryRun: self.dryRun).launchCompat(setDefault: setDefault)
                if let why = r.failure { self.add("register: \(why)") }
                if case .failed(let why) = r.mapping { self.add("config.vdf: \(why)") }
                done(r)
            }
        }
    }

    // MARK: Install / restore / uninstall jobs
    func requestInstall() {
        confirmSteamClosed(.install) { [weak self] in self?.startJob() }
    }

    func startJob() {
        showAppManagement = false; failed = false; logLines = []; finishing = false
        switch previewMode {
        case .install:
            jobTitle = L("Setting up Gluon")
            tasks = [TaskRow(id: "quit", title: L("Quit Steam"), detail: L("Waiting")),
                     TaskRow(id: "register", title: L("Connect Gluon to Steam"), detail: L("Waiting")),
                     TaskRow(id: "enabler", title: L("Prepare the Steam app"), detail: L("Waiting"))]
            if setDefault { tasks.append(TaskRow(id: "default", title: L("Use Gluon for Windows games"), detail: L("Windows-only games"))) }
            tasks.append(TaskRow(id: "reopen", title: L("Reopen Steam"), detail: L("Waiting")))
        case .restore, .uninstall:
            jobTitle = previewMode == .restore ? L("Restoring Steam") : L("Removing Gluon")
            tasks = [TaskRow(id: "quit", title: L("Quit Steam"), detail: L("Waiting")),
                     TaskRow(id: "remove", title: L("Remove Gluon from Steam"), detail: L("Waiting"))]
            if previewMode == .restore { tasks.append(TaskRow(id: "reopen", title: L("Reopen Steam"), detail: L("Waiting"))) }
            if previewMode == .uninstall { tasks.append(TaskRow(id: "files", title: L("Remove Gluon's files"), detail: L("Waiting"))) }
        }
        route = .progress
        job = Task { await runJob() }
    }

    private func begin(_ id: String, _ detail: String) {
        guard let i = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[i].status = .running; tasks[i].detail = detail; tasks[i].started = Date()
    }
    private func finish(_ id: String, _ detail: String = L("Done")) {
        guard let i = tasks.firstIndex(where: { $0.id == id }), tasks[i].status != .done else { return }
        tasks[i].status = .done; tasks[i].detail = detail
        tasks[i].seconds = Int(Date().timeIntervalSince(tasks[i].started ?? Date()))
    }
    private func fail(_ id: String, _ detail: String) {
        if let i = tasks.firstIndex(where: { $0.id == id }) { tasks[i].status = .failed; tasks[i].detail = detail }
        failed = true
    }
    private func advance(_ s: InstallStep) {
        switch s {
        case .register: begin("register", L("Connecting…"))
        case .enabler: finish("register"); begin("enabler", L("Preparing the Steam app. This can take a minute…"))
        case .setDefault: finish("enabler"); finish("register"); begin("default", L("Updating Steam's settings…"))
        }
    }
    var enablerRunning: Bool { tasks.first { $0.id == "enabler" }?.status == .running }

    private func runJob() async {
        guard let rt = runtime else { fail("quit", L("Gluon's own files are missing. Download Gluon again and replace this copy.")); return }
        let uninstall = previewMode != .install
        begin("quit", L("Closing Steam…"))
        if !dryRun, !(await SteamControl.quit()) { fail("quit", L("Steam is still open. Quit Steam yourself (Steam menu, then Quit), then press Try again.")); return }
        finish("quit")
        let flow = SetupFlow(SteamSetup(runtime: rt, paths: paths, steamApp: steamPath ?? state.steamAppPath ?? "/Applications/Steam.app", dryRun: dryRun))
        let onLine: (String) -> Void = { [weak self] l in Task { @MainActor in self?.add(l) } }
        let first = uninstall ? "remove" : "register"
        begin(first, uninstall ? L("Undoing the changes…") : L("Connecting…"))
        do {
            if uninstall { try await flow.uninstall(onLine: onLine) }
            else { try await flow.install(skipGptk: true, setDefault: setDefault, onStep: { [weak self] s in Task { @MainActor in self?.advance(s) } }, onLine: onLine) }
            if Task.isCancelled { return }
        } catch {
            if Task.isCancelled { return }
            add("\(error)")
            let denied = (error as? SetupError)?.isPermissionDenied ?? false
            showAppManagement = denied
            let cur = tasks.first { $0.status == .running }?.id ?? first
            fail(cur, denied ? L("Allow it in System Settings, then press Try again.") : L("Something went wrong. Press Try again. If it keeps happening, open Show details and share the log in a bug report."))
            return
        }
        for t in tasks where t.status == .running || (t.id != "reopen" && t.id != "quit" && t.status == .waiting) { finish(t.id) }
        switch previewMode {
        case .install:
            begin("reopen", L("Opening Steam…"))
            if !dryRun, let app = steamPath { _ = await SteamControl.launch(appPath: app) }
            finish("reopen")
            state.setupComplete = true; state.steamMode = .installed; state.defaultForWindowsGames = setDefault
            state.steamAppPath = steamPath
        case .restore:
            begin("reopen", L("Opening Steam…"))
            if !dryRun, let app = steamPath ?? state.steamAppPath { _ = await SteamControl.launch(appPath: app) }
            finish("reopen")
            state.steamMode = nil; state.defaultForWindowsGames = false
        case .uninstall:
            begin("files", L("Removing…"))
            if !dryRun {
                for n in ["app-state.json", "settings.json", "gptk"] { try? FileManager.default.removeItem(at: paths.appSupport.appendingPathComponent(n)) }
            } else { add("[dry-run] would remove app-state.json, settings.json and gptk from \(paths.appSupport.path)") }
            finish("files")
            state = SetupState(); gptkImported = false
        }
        if !dryRun || previewMode == .install { try? state.save(paths) }
        try? await Task.sleep(nanoseconds: 700_000_000)
        route = previewMode == .uninstall && !dryRun ? .welcome : .home
        refreshHome()
    }

    func cancelJob() {
        showCancel = false
        job?.cancel()
        guard previewMode == .install, let rt = runtime else { route = .home; return }
        let dry = dryRun
        Task {
            if !dry { try? await SetupFlow(SteamSetup(runtime: rt, paths: paths, steamApp: steamPath ?? state.steamAppPath ?? "/Applications/Steam.app")).uninstall() }
            route = .connect
        }
    }

    // MARK: Home
    func refreshHome() {
        games = SteamLibrary(steamSupport: paths.steamSupport).games()
        gptkImported = runtime.map { GptkImporter(runtime: $0, paths: paths).isImported() } ?? gptkImported
        refreshConfigDefault()
        Task {
            steamRunning = await SteamControl.isRunning()
            // A choice saved while Steam was open is written as soon as Steam is seen closed.
            if !steamRunning, !defaultBusy, let c = configDefault, c != state.defaultForWindowsGames, applySavedDefault() {
                refreshConfigDefault()
            }
            await refreshTryOut()
        }
    }
    func openSteam() {
        guard let app = steamPath ?? state.steamAppPath else { return }
        if state.steamMode == .compatibility, runtime != nil {
            launchCompat(setDefault: state.defaultForWindowsGames) { _ in }
        } else if !dryRun {
            Task {
                steamRunning = await SteamControl.isRunning()
                refreshConfigDefault()
                if !steamRunning { _ = applySavedDefault(); _ = await SteamControl.launch(appPath: app) }
                else if defaultPending { confirmSteamClosed(.openSteam) { self.restartSteamToApplyDefault() } }
                else { _ = await SteamControl.launch(appPath: app) }   // already open: just bring it forward
            }
        }
    }

    // MARK: "Use Gluon for all Windows games"
    /// What config.vdf has now (read from disk, never cached by hand); `nil` while there is no config.vdf.
    func refreshConfigDefault() { configDefault = SteamLibrary(steamSupport: paths.steamSupport).globalDefaultIsGluon() }

    /// The saved choice is not in config.vdf yet. Only possible while Steam runs, because Steam rewrites config.vdf on exit.
    var defaultPending: Bool { steamRunning && configDefault.map { $0 != state.defaultForWindowsGames } == true }

    /// Saves the choice at once. With Steam closed it is also written to config.vdf; with Steam open it waits for the next
    /// time Steam is opened from Gluon (`openSteam`) or "Restart Steam now" (`restartSteamToApplyDefault`).
    func requestGlobalDefault(_ on: Bool) {
        guard on != state.defaultForWindowsGames, !defaultBusy else { return }
        let before = state.defaultForWindowsGames
        defaultNote = nil
        state.defaultForWindowsGames = on
        try? state.save(paths)
        Task {
            steamRunning = await SteamControl.isRunning()
            if !steamRunning, !applySavedDefault() {
                state.defaultForWindowsGames = before
                try? state.save(paths)
            }
            refreshConfigDefault()
        }
    }

    /// Writes the saved choice to config.vdf. Steam must be closed (else nothing happens and the choice stays pending).
    /// Returns false, with `defaultNote` set, when the edit failed.
    private func applySavedDefault() -> Bool {
        guard let rt = runtime, let app = steamPath ?? state.steamAppPath else {
            defaultNote = L("Gluon could not change this. Nothing was changed. Try again."); return false
        }
        if dryRun { add("[dry-run] would set the global default to \(state.defaultForWindowsGames)"); return true }
        do { _ = try SteamSetup(runtime: rt, paths: paths, steamApp: app).setGlobalDefault(state.defaultForWindowsGames); return true }
        catch {
            add("config.vdf: \(error)")
            defaultNote = L("Gluon could not change this. Nothing was changed. Try again."); return false
        }
    }

    /// "Restart Steam now": quits Steam (macOS quit event), applies the saved choice, reopens it the way the current mode does.
    func restartSteamToApplyDefault() {
        guard !defaultBusy, let app = steamPath ?? state.steamAppPath else { return }
        defaultBusy = true; defaultNote = nil
        Task { @MainActor in
            defer { defaultBusy = false }
            if !dryRun, !(await SteamControl.quit()) {
                defaultNote = L("Steam is still open. Quit Steam yourself (Steam menu, then Quit), then press Try again."); return
            }
            steamRunning = false
            _ = applySavedDefault()
            await reopenSteam(app: app)
            steamRunning = await SteamControl.isRunning()
            refreshConfigDefault()
        }
    }

    /// Reopens Steam the way the current mode does (try-out: Gluon's own launch with the enabler; installed: plain open).
    private func reopenSteam(app: String) async {
        guard !dryRun else { return }
        if state.steamMode == .compatibility, let rt = runtime {
            _ = await SteamSetup(runtime: rt, paths: paths, steamApp: app).launchCompat(setDefault: state.defaultForWindowsGames)
        } else { _ = await SteamControl.launch(appPath: app) }
    }

    func saveSettings() { try? settings.save(paths) }
    func moveToApplications() {
        Task { if await AppLocation.moveToApplications() { NSApp.terminate(nil) } else { moveFailed = true } }
    }
    func quitApp() { NSApp.terminate(nil) }
}

/// Which "Steam is open" confirmation is showing (different wording; both end in the same quit flow).
enum QuitPrompt { case install, openSteam }
