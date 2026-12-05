import Foundation
import GluonCore

// MARK: - Install / restore / uninstall jobs

extension AppModel {
    /// How long the finished progress screen stays up before the app moves on.
    private static let finishPause: UInt64 = 700_000_000

    var enablerRunning: Bool { tasks.first { $0.id == JobStepID.enabler }?.status == .running }

    func requestInstall() {
        confirmSteamClosed(.install) { [weak self] in self?.startJob() }
    }

    func startJob() {
        showAppManagement = false
        failed = false
        logLines = []
        jobTitle = SetupJobPlan.title(for: previewMode)
        tasks = SetupJobPlan.steps(for: previewMode, setDefault: setDefault)
            .map { TaskRow(id: $0.id, title: $0.title, detail: $0.detail) }
        route = .progress
        job = Task { await runJob() }
    }

    func cancelJob() {
        showCancel = false
        job?.cancel()
        guard previewMode == .install, let runtime else {
            route = .home
            return
        }
        let dry = dryRun
        Task {
            if !dry {
                let app = knownSteamApp ?? SteamSetup.defaultSteamApp
                try? await SetupFlow(makeSetup(runtime: runtime, app: app)).uninstall()
            }
            route = .connect
        }
    }

    // MARK: Row bookkeeping

    private func begin(_ id: String, _ detail: String) { tasks.begin(id, detail) }

    private func finish(_ id: String, _ detail: String = L("Done")) { tasks.finish(id, detail) }

    private func fail(_ id: String, _ detail: String) {
        tasks.fail(id, detail)
        failed = true
    }

    /// Moves the progress rows along as the install flow reports its steps.
    private func advance(_ step: InstallStep) {
        switch step {
        case .register:
            begin(JobStepID.register, L("Connecting…"))
        case .enabler:
            finish(JobStepID.register)
            begin(JobStepID.enabler, L("Preparing the Steam app. This can take a minute…"))
        case .setDefault:
            finish(JobStepID.enabler)
            finish(JobStepID.register)
            begin(JobStepID.setDefault, L("Updating Steam's settings…"))
        }
    }

    // MARK: The job itself

    private func runJob() async {
        guard let runtime else {
            fail(JobStepID.quit, Self.missingRuntimeMessage)
            return
        }
        let removing = previewMode.isRemoval
        guard await quitSteam() else { return }

        let flow = SetupFlow(makeSetup(runtime: runtime, app: knownSteamApp ?? SteamSetup.defaultSteamApp,
                                       dryRun: dryRun))
        let firstStep = removing ? JobStepID.remove : JobStepID.register
        begin(firstStep, removing ? L("Undoing the changes…") : L("Connecting…"))
        do {
            if removing {
                try await flow.uninstall(onLine: logSink())
            } else {
                try await flow.install(skipGptk: true, setDefault: setDefault,
                                       onStep: { [weak self] step in Task { @MainActor in self?.advance(step) } },
                                       onLine: logSink())
            }
            if Task.isCancelled { return }
        } catch {
            if Task.isCancelled { return }
            reportFailure(error, defaultRow: firstStep)
            return
        }

        completePendingRows()
        switch previewMode {
        case .install: await finishInstall()
        case .restore: await finishRestore()
        case .uninstall: finishUninstall()
        }
        if !dryRun || previewMode == .install { try? state.save(paths) }
        try? await Task.sleep(nanoseconds: Self.finishPause)
        route = previewMode == .uninstall && !dryRun ? .welcome : .home
        refreshHome()
    }

    /// First row: closes Steam. Returns false (row failed) when Steam would not quit.
    private func quitSteam() async -> Bool {
        begin(JobStepID.quit, L("Closing Steam…"))
        if !dryRun, !(await steam.quit()) {
            fail(JobStepID.quit, Self.steamStillOpenMessage)
            return false
        }
        finish(JobStepID.quit)
        return true
    }

    private func reportFailure(_ error: Error, defaultRow: String) {
        add("\(error)")
        let denied = (error as? SetupError)?.isPermissionDenied ?? false
        showAppManagement = denied
        let row = tasks.first { $0.status == .running }?.id ?? defaultRow
        fail(row, denied
            ? L("Allow it in System Settings, then press Try again.")
            : L("Something went wrong. Press Try again. If it keeps happening, open Show details and share the log in a bug report."))
    }

    /// Everything the flow ran through is done; only the rows after it (reopen) and the first one are handled
    /// elsewhere.
    private func completePendingRows() {
        for row in tasks where row.status == .running
            || (row.id != JobStepID.reopen && row.id != JobStepID.quit && row.status == .waiting) {
            finish(row.id)
        }
    }

    private func finishInstall() async {
        await reopenSteamRow(app: steamPath)
        state.setupComplete = true
        state.steamMode = .installed
        state.defaultForWindowsGames = setDefault
        state.steamAppPath = steamPath
    }

    private func finishRestore() async {
        await reopenSteamRow(app: knownSteamApp)
        state.steamMode = nil
        state.defaultForWindowsGames = false
    }

    private func finishUninstall() {
        begin(JobStepID.files, L("Removing…"))
        if dryRun {
            let names = Paths.userDataNames
            let list = names.dropLast().joined(separator: ", ") + " and " + (names.last ?? "")
            add("[dry-run] would remove \(list) from \(paths.appSupport.path)")
        } else {
            paths.removeUserData()
        }
        finish(JobStepID.files)
        state = SetupState()
        gptkImported = false
    }

    private func reopenSteamRow(app: String?) async {
        begin(JobStepID.reopen, L("Opening Steam…"))
        if !dryRun, let app { _ = await steam.launch(appPath: app) }
        finish(JobStepID.reopen)
    }
}
