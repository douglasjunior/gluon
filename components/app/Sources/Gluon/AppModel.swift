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
    @Published var showQuitConfirm = false
    @Published var showPostpone = false
    @Published var showCancel = false
    @Published var showRemoveConfirm = false
    @Published var showDirectXDetails = false
    @Published var showPreviewDetails = false
    @Published var showAppManagement = false
    @Published var moveNeeded = AppLocation.isUnstable()
    @Published var moveFailed = false

    // Home
    @Published var games: [GameEntry] = []
    @Published var steamRunning = false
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
    var modalOpen: Bool { showSettings || showSteamChoice || showQuitConfirm || showPostpone || showCancel || showRemoveConfirm || showAppManagement }
    var requiredOK: Bool { checks.count == 5 && checks.allSatisfy { !$0.required || $0.status == .ok } }

    func bootstrap() {
        state = SetupState.load(paths)
        settings = AppSettings.load(paths)
        setDefault = state.defaultForWindowsGames
        gptkImported = runtime.map { GptkImporter(runtime: $0, paths: paths).isImported() } ?? false
        route = state.setupComplete ? .home : .welcome
        if route == .home { refreshHome() }
        Task { steamInstalls = await SteamLocator.locate(home: paths.home); steamChecked = true }
    }

    func add(_ s: String) { log.add(s); logLines.append(s); if logLines.count > 400 { logLines.removeFirst(100) } }

    func go(_ r: Route) { withAnimation(.easeInOut(duration: 0.15)) { route = r }; if r == .check { runChecks() }
        if r == .directx { gptkFound = GptkImporter.findDownloaded(in: paths.downloads) } }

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
        guard let rt = runtime, let app = steamPath else { return }
        Task {
            let r = await CompatLauncher(runtime: rt, paths: paths).launch(steamApp: app, dryRun: dryRun)
            if r.hardenedRuntime { compatNote = L("This version of Steam may block the try-out mode. If your games do not offer Gluon, go back and choose Install into Steam.") }
            state.steamMode = .compatibility; state.setupComplete = true; try? state.save(paths)
            if !r.launched { compatNote = L("Gluon could not open Steam. Open Steam yourself, or go back and choose Install into Steam.") } else { route = .home; refreshHome() }
        }
    }

    // MARK: Install / restore / uninstall jobs
    func requestInstall() {
        Task { if await SteamControl.isRunning() && !dryRun { showQuitConfirm = true } else { startJob() } }
    }

    func startJob() {
        showQuitConfirm = false; showAppManagement = false; failed = false; logLines = []; finishing = false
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
        case .none: break
        }
    }
    var enablerRunning: Bool { tasks.first { $0.id == "enabler" }?.status == .running }

    private func runJob() async {
        guard let rt = runtime else { fail("quit", L("Gluon's own files are missing. Download Gluon again and replace this copy.")); return }
        let uninstall = previewMode != .install
        begin("quit", L("Closing Steam…"))
        if !dryRun, !(await SteamControl.quit()) { fail("quit", L("Steam is still open. Quit Steam yourself (Steam menu, then Quit), then press Try again.")); return }
        finish("quit")
        let inst = SteamInstaller(runtime: rt, dryRun: dryRun)
        let first = uninstall ? "remove" : "register"
        begin(first, uninstall ? L("Undoing the changes…") : L("Connecting…"))
        do {
            let r = try await inst.run(setDefault: setDefault, uninstall: uninstall,
                                       onStep: { [weak self] s in Task { @MainActor in self?.advance(s) } },
                                       onLine: { [weak self] l in Task { @MainActor in self?.add(l) } })
            if Task.isCancelled { return }
            if !r.ok {
                let denied = r.output.contains("Operation not permitted")
                showAppManagement = denied
                let cur = tasks.first { $0.status == .running }?.id ?? first
                fail(cur, denied ? L("Allow it in System Settings, then press Try again.") : L("Something went wrong. Press Try again. If it keeps happening, open Show details and share the log in a bug report."))
                return
            }
        } catch {
            add("\(error)"); fail(first, L("Something went wrong. Press Try again. If it keeps happening, open Show details and share the log in a bug report.")); return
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
            if !dry { _ = try? await SteamInstaller(runtime: rt).run(setDefault: false, uninstall: true) }
            route = .connect
        }
    }

    // MARK: Home
    func refreshHome() {
        games = SteamLibrary(steamSupport: paths.steamSupport).games()
        gptkImported = runtime.map { GptkImporter(runtime: $0, paths: paths).isImported() } ?? gptkImported
        Task { steamRunning = await SteamControl.isRunning() }
    }
    func openSteam() {
        guard let app = steamPath ?? state.steamAppPath else { return }
        if state.steamMode == .compatibility, let rt = runtime {
            Task { _ = await CompatLauncher(runtime: rt, paths: paths).launch(steamApp: app, dryRun: dryRun) }
        } else if !dryRun { Task { _ = await SteamControl.launch(appPath: app) } }
    }

    func saveSettings() { try? settings.save(paths) }
    func moveToApplications() {
        Task { if await AppLocation.moveToApplications() { NSApp.terminate(nil) } else { moveFailed = true } }
    }
    func quitApp() { NSApp.terminate(nil) }
}
