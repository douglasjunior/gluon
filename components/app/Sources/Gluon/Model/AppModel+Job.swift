import Foundation
import GluonCore
import GluonKit

extension AppModel {
    /// How long the finished progress screen stays up before the app moves on.
    private static let finishPause: UInt64 = 700_000_000

    /// A step that cannot stop half way is running (`SetupJobPlan.uninterruptibleSteps`): Cancel waits.
    var uninterruptibleStepRunning: Bool {
        progress.rows.contains { SetupJobPlan.uninterruptibleSteps.contains($0.id) && $0.status == .running }
    }

    func requestInstall() {
        confirmSteamClosed(.install) { [weak self] in self?.startJob() }
    }

    func startJob() {
        // Continue waits for a runtime choice, so a setup always has one; removals do not use it.
        guard let request = JobRequest(kind: previewMode, variant: setupVariant) else { return }
        presented = nil
        progress.failed = false
        logLines = []
        progress.title = SetupJobPlan.title(for: previewMode)
        progress.rows = SetupJobPlan.steps(for: previewMode, setDefault: setDefault,
                                           variant: setupVariant ?? WineVariant.fallback)
            .map { TaskRow(id: $0.id, title: $0.title, detail: $0.detail) }
        route = .progress
        job = Task { await runJob(request) }
    }

    /// Back from a failed job: nothing to undo, so it only leaves the progress screen.
    func leaveFailedJob(to exit: SetupJobPlan.CancelOutcome) {
        go(exit == .home ? .home : .connect)
    }

    func cancelJob() {
        presented = nil
        job?.cancel()
        let steamTouched = progress.rows.first(where: { $0.id == JobStepID.quit })?.status != .waiting
        // `state` records a setup only once a job succeeds, so it still tells whether one was there before this job.
        switch SetupJobPlan.cancelOutcome(for: previewMode, steamTouched: steamTouched,
                                          reinstall: previewMode.isSetup && state.steamMode != nil) {
        case .home:
            route = .home
        case .connect:
            route = .connect
        case .undoThenConnect:
            let setup = makeSetup(app: knownSteamApp ?? SteamSetup.defaultSteamApp)
            Task {
                do {
                    try await SetupFlow(setup).uninstall(onLine: logSink())
                } catch {
                    add("Undoing the cancelled install: \(error)")
                }
                route = .connect
            }
        }
    }

    // MARK: Row bookkeeping

    private func finish(_ id: String, _ detail: String = L("Done")) { progress.rows.finish(id, detail) }

    private func fail(_ id: String, _ detail: String) {
        progress.rows.fail(id, detail)
        progress.failed = true
    }

    /// Moves the progress rows along as the setup flow reports its steps.
    private func advance(_ step: InstallStep) {
        switch step {
        case .legacyCompat:
            progress.rows.begin(JobStepID.legacyCompat, L("Downloading from Valve…"))
        case .register:
            finish(JobStepID.legacyCompat)
            progress.rows.begin(JobStepID.register, L("Connecting…"))
        case .enabler:
            finish(JobStepID.register)
            progress.rows.begin(JobStepID.enabler, L("Preparing the Steam app. This can take a minute…"))
        case .setDefault:
            finish(JobStepID.enabler)
            finish(JobStepID.register)
            progress.rows.begin(JobStepID.setDefault, L("Updating Steam's settings…"))
        case .openSteam:
            finish(JobStepID.legacyCompat)
            progress.rows.begin(JobStepID.openTryOut, L("Opening Steam…"))
        }
    }

    // MARK: The job itself

    private func runJob(_ request: JobRequest) async {
        let flow = SetupFlow(makeSetup(app: knownSteamApp ?? SteamSetup.defaultSteamApp))
        if let variant = request.variant, !(await provideRuntime(flow, variant: variant)) { return }
        guard await quitSteam(), await runSteamSteps(flow, request) else {
            settings = GluonSettings.load(paths)   // a failed setup may have reset them
            return
        }

        completePendingRows()
        switch request {
        case .install:
            await reopenSteamRow(app: steamPath)
            recordSetup(mode: .installed, variant: request.variant)
        case .tryOut: recordSetup(mode: .compatibility, variant: request.variant)
        case .restore: await finishRestore()
        case .uninstall: await finishUninstall()
        }
        saveState()
        try? await Task.sleep(nanoseconds: Self.finishPause)
        route = request.kind == .uninstall && !dryRun ? .welcome : .home
        refreshHome()
    }

    /// The job's work on Steam once Steam is closed. Returns false when it failed (its row says why) or was cancelled.
    private func runSteamSteps(_ flow: SetupFlow, _ request: JobRequest) async -> Bool {
        let firstStep = SetupJobPlan.firstSteamStep(for: request.kind)
        progress.rows.begin(firstStep, Self.firstStepDetail(request.kind))
        do {
            switch request {
            case .install(let variant):
                try await flow.install(defaultVariant: variant, skipGptk: true, setDefault: setDefault,
                                       onStep: { [weak self] step in Task { @MainActor in self?.advance(step) } },
                                       onLine: logSink())
            case .tryOut(let variant):
                let result = try await flow.tryOut(
                    defaultVariant: variant, setDefault: setDefault,
                    onStep: { [weak self] step in Task { @MainActor in self?.advance(step) } }, onLine: logSink())
                if !result.launched {
                    fail(JobStepID.openTryOut, Self.tryOutFailure(result))
                    return false
                }
            case .restore, .uninstall:
                try await flow.uninstall(onLine: logSink())
            }
            return !Task.isCancelled
        } catch {
            if !Task.isCancelled { reportFailure(error, defaultRow: firstStep) }
            return false
        }
    }

    private static func firstStepDetail(_ kind: JobKind) -> String {
        switch kind {
        case .install, .tryOut: return L("Downloading from Valve…")
        case .restore, .uninstall: return L("Undoing the changes…")
        }
    }

    private static func tryOutFailure(_ result: CompatLaunchResult) -> String {
        result.failure != nil
            ? L("Gluon could not set itself up in Steam, so it did not open Steam. Show details has the "
                + "reason; you can also go back and choose Install into Steam.")
            : L("Gluon could not open Steam. Open Steam yourself, or go back and choose Install into Steam.")
    }

    /// A setup's first row: the chosen runtime, downloaded while Steam is still open. Returns false (row failed) when
    /// it cannot be installed.
    private func provideRuntime(_ flow: SetupFlow, variant: WineVariant) async -> Bool {
        progress.rows.begin(JobStepID.runtime, L("Checking…"))
        if catalog == nil { await refreshCatalog() }
        let release: RuntimeRelease
        switch runtimeRelease(variant) {
        case .success(let listed): release = listed
        case .failure(let refusal):
            // An installed runtime serves when none can be downloaded: a development link, or the runtime a newer
            // one that needs the latest Gluon would have replaced.
            if runtimeStore.installed(variant) != nil {
                finish(JobStepID.runtime, L("Already installed"))
                return true
            }
            add("\(refusal)")
            fail(JobStepID.runtime, refusal.message)
            return false
        }
        do {
            try await flow.provideRuntime(.download(variant, release), onPhase: { [weak self] phase in
                Task { @MainActor in self?.progress.rows.update(JobStepID.runtime, phase.detail) }
            }, onLine: logSink())
        } catch let failure as RuntimeInstallFailure {
            add("\(failure)")
            fail(JobStepID.runtime, failure.message)
            return false
        } catch {
            if !Task.isCancelled { reportFailure(error, defaultRow: JobStepID.runtime) }
            return false
        }
        if Task.isCancelled { return false }
        finish(JobStepID.runtime)
        refreshRuntimes()
        return true
    }

    /// First row: closes Steam. Returns false (row progress.failed) when Steam would not quit.
    private func quitSteam() async -> Bool {
        progress.rows.begin(JobStepID.quit, L("Closing Steam…"))
        if !dryRun, !(await SteamControl.quit()) {
            fail(JobStepID.quit, Self.steamStillOpenMessage)
            return false
        }
        finish(JobStepID.quit)
        return true
    }

    private func reportFailure(_ error: Error, defaultRow: String) {
        add("\(error)")
        let denied = (error as? SetupError)?.isPermissionDenied ?? false
        if denied { presented = .appManagement }
        let row = progress.rows.first { $0.status == .running }?.id ?? defaultRow
        fail(row, denied
            ? L("Allow it in System Settings, then press Try again.")
            : L("""
            Something went wrong. Press Try again. If it keeps happening, open Show details \
            and share the log in a bug report.
            """))
    }

    /// Everything the flow ran through is done; only the rows after it (reopen) and the first one are handled
    /// elsewhere.
    private func completePendingRows() {
        for row in progress.rows where row.status == .running
            || (row.id != JobStepID.reopen && row.id != JobStepID.quit && row.status == .waiting) {
            finish(row.id)
        }
    }

    /// Saves a finished setup: how Gluon is attached to Steam and the choices it was set up with.
    private func recordSetup(mode: SteamMode, variant: WineVariant?) {
        state.setupComplete = true
        state.steamMode = mode
        state.defaultForWindowsGames = setDefault
        state.steamAppPath = steamPath
        settings = GluonSettings.load(paths)
        if dryRun, let variant { settings.defaultVariant = variant }
    }

    private func finishRestore() async {
        await reopenSteamRow(app: knownSteamApp)
        state.steamMode = nil
        state.defaultForWindowsGames = false
    }

    private func finishUninstall() async {
        progress.rows.begin(JobStepID.files, L("Removing…"))
        if dryRun {
            let names = paths.userData.map(\.lastPathComponent)
            let list = names.dropLast().joined(separator: ", ") + " and " + (names.last ?? "")
            add("[dry-run] would remove \(list) from \(paths.appSupport.path)")
        } else {
            let paths = paths
            // The runtimes are large; deleting them must not stall the window.
            await Task.detached(priority: .userInitiated) { paths.removeUserData() }.value
        }
        finish(JobStepID.files)
        state = SetupState()
        setDefault = state.defaultForWindowsGames
        settings = GluonSettings()
        gptkImported = false
        refreshRuntimes()
    }

    private func reopenSteamRow(app: String?) async {
        progress.rows.begin(JobStepID.reopen, L("Opening Steam…"))
        if !dryRun, let app { _ = await SteamControl.launch(appPath: app) }
        finish(JobStepID.reopen)
    }
}
