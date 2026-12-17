import AppKit
import GluonCore
import GluonKit

/// The installed runtimes and their downloads from Home and Settings (ADR 0057). The setup wizard downloads its
/// runtime through `SetupFlow` instead (AppModel+Job.swift).
extension AppModel {
    var runtimeStore: RuntimeStore { RuntimeStore(paths: paths) }

    /// The runtime of games that choose none.
    var defaultVariant: WineVariant { settings.defaultVariant ?? WineVariant.fallback }

    /// This Mac's macOS can run the runtime.
    func isSupported(_ variant: WineVariant) -> Bool { variant.isSupported(on: macOS) }

    func isInstalled(_ variant: WineVariant) -> Bool { runtimeStatus[variant]?.isInstalled ?? false }

    // MARK: Catalog

    /// The catalog at hand without the network (the cached one, verified again), so the window opens with it.
    func loadCachedCatalog() { apply(RuntimeCatalogLoader.make(paths: paths).cached()) }

    /// Fetches the newest catalog; the cached one stands in when that fails. Joins a refresh already running.
    func refreshCatalog() async {
        if let running = catalogTask { return await running.value }
        let loader = RuntimeCatalogLoader.make(paths: paths)
        let task = Task { [weak self] in
            let load = await loader.refresh()
            guard let self else { return }
            apply(load)
            refreshRuntimes()
            catalogTask = nil
            catalogRefreshing = false
        }
        catalogTask = task
        catalogRefreshing = true
        await task.value
    }

    private func apply(_ load: CatalogLoad) {
        if let failure = load.failure { add("Runtime catalog: \(failure)") }
        if let fresh = load.catalog { catalog = fresh }
        catalogFailure = catalog == nil ? load.failure : nil
    }

    /// Home's "Check for updates": a newer runtime shows in Settings, a newer Gluon on the releases page.
    func checkForUpdates() {
        Task { await refreshCatalog() }
        NSWorkspace.shared.open(AppLinks.releases)
    }

    /// The release a download of `variant` installs, or why there is none (`RuntimeDownloadGate`).
    func runtimeRelease(_ variant: WineVariant) -> Result<RuntimeRelease, RuntimeInstallFailure> {
        RuntimeDownloadGate.release(of: variant, in: catalog, canVerifySignatures: runtimeSigningTeam != nil)
    }

    /// Why `variant`'s runtime cannot be downloaded, when trying again cannot help (a runtime of another format, a
    /// development copy). Shown where a download would start; a missing catalog is shown once, with a retry.
    func runtimeRefusal(_ variant: WineVariant) -> RuntimeInstallFailure? {
        guard case .failure(let failure) = runtimeRelease(variant), !failure.canRetry else { return nil }
        return failure
    }

    /// The note under a runtime in Settings: a refusal that matters for it. A development link is never replaced, and
    /// a development copy only matters to a runtime that has something to download.
    func runtimeNote(_ variant: WineVariant) -> String? {
        let status = runtimeStatus[variant] ?? .notInstalled
        guard status != .linked, let refusal = runtimeRefusal(variant),
              refusal != .developmentCopy || !status.isUpToDate else { return nil }
        return refusal.message
    }

    /// Setup can go on with `variant`: its runtime is installed, or it can be downloaded.
    func canProvide(_ variant: WineVariant) -> Bool {
        isInstalled(variant) || (try? runtimeRelease(variant).get()) != nil
    }

    /// The catalog could not be had at all: setup and Settings say so, with a retry.
    var catalogUnavailable: Bool { catalog == nil && catalogFailure != nil }

    // MARK: Installed runtimes

    /// Re-reads what is installed.
    func refreshRuntimes() {
        let store = runtimeStore
        runtimeStatus = Dictionary(uniqueKeysWithValues: WineVariant.allCases.map {
            ($0, store.status(of: $0, in: catalog))
        })
    }

    /// Measures the installed runtimes for Settings, off the main thread: a runtime holds many thousand files.
    func refreshRuntimeSizes() {
        let store = runtimeStore
        Task {
            runtimeSizes = await Task.detached(priority: .utility) {
                var sizes: [WineVariant: Int64] = [:]
                for runtime in store.installedRuntimes() {
                    sizes[runtime.variant] = store.diskUsage(of: runtime.variant)
                }
                return sizes
            }.value
        }
    }

    /// Installs or updates a runtime from the catalog, joining a download of it that is already running. The runtime
    /// is claimed (`RuntimeDownloads.claim`) and its task recorded before anything waits, so its buttons turn off at
    /// once, a second request joins the first, and Cancel reaches the task even while Rosetta is being installed.
    /// Returns whether it is installed afterwards.
    @discardableResult
    func downloadRuntime(_ variant: WineVariant) async -> Bool {
        guard isSupported(variant) else { return false }
        if let running = runtimeTasks[variant] { return await running.value }
        if catalog == nil { await refreshCatalog() }
        let release: RuntimeRelease
        switch runtimeRelease(variant) {
        case .success(let listed): release = listed
        case .failure(let refusal):
            runtimeDownloads.refuse(variant, refusal)
            return false
        }
        if dryRun {
            add("[dry-run] would download \(release.url.absoluteString) into \(paths.runtimeDir(variant).path)")
            return false
        }
        guard runtimeDownloads.claim(variant) else { return false }
        let task = Task { [weak self] () -> Bool in
            guard let self else { return false }
            let outcome = await performDownload(variant, release: release)
            runtimeDownloads.finish(variant, outcome)
            runtimeTasks[variant] = nil
            refreshRuntimes()
            refreshRuntimeSizes()
            if outcome == .installed { clearPendingRuntime(variant) }
            return outcome == .installed
        }
        runtimeTasks[variant] = task
        return await task.value
    }

    private func performDownload(_ variant: WineVariant, release: RuntimeRelease) async -> RuntimeDownloads.Outcome {
        let rosettaReady = await ensureRosetta(for: variant)
        if Task.isCancelled { return .cancelled }
        guard rosettaReady else { return .failed(.rosettaMissing) }
        var installer = RuntimeInstaller(paths: paths)
        installer.macOS = macOS
        installer.signature.teamID = runtimeSigningTeam
        do {
            try await installer.install(variant, release: release) { phase in
                Task { @MainActor [weak self] in self?.runtimeDownloads.advance(variant, to: phase) }
            }
            return .installed
        } catch is CancellationError {
            return .cancelled
        } catch {
            add("Runtime \(variant.rawValue): \(error)")
            return .failed(error as? RuntimeInstallFailure ?? .other("\(error)"))
        }
    }

    func cancelRuntimeDownload(_ variant: WineVariant) { runtimeTasks[variant]?.cancel() }

    /// Removes a runtime; while a game runs on it, Settings says to close the game first.
    func removeRuntime(_ variant: WineVariant) {
        guard !dryRun else {
            add("[dry-run] would remove \(paths.runtimeDir(variant).path)")
            return
        }
        let store = runtimeStore
        Task {
            do {
                try await Task.detached(priority: .userInitiated) { try store.remove(variant) }.value
                runtimeDownloads.finish(variant, .cancelled)
            } catch {
                add("Could not remove the \(variant.rawValue) runtime: \(error)")
                runtimeDownloads.refuse(variant, error as? RuntimeInstallFailure ?? .other("\(error)"))
            }
            refreshRuntimes()
            refreshRuntimeSizes()
        }
    }

    /// Settings' default runtime. One that is not installed is downloaded first and becomes the default only once it
    /// is installed, so games never default to a runtime they cannot start on.
    func chooseDefaultVariant(_ variant: WineVariant) {
        guard variant != settings.defaultVariant, isSupported(variant) else { return }
        guard !isInstalled(variant) else { return saveDefaultVariant(variant) }
        Task { if await downloadRuntime(variant) { saveDefaultVariant(variant) } }
    }

    private func saveDefaultVariant(_ variant: WineVariant) {
        settings.defaultVariant = variant
        saveSettings()
    }
}
