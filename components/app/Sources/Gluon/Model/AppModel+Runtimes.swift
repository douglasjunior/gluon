import Foundation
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

    func loadCatalog() {
        do { catalog = try RuntimeCatalog.bundled() } catch { add("Could not read the runtime list: \(error)") }
    }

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

    /// Installs or updates a runtime from the catalog, joining a download of it that is already running. Returns
    /// whether it is installed afterwards.
    @discardableResult
    func downloadRuntime(_ variant: WineVariant) async -> Bool {
        guard isSupported(variant) else { return false }
        if let running = runtimeTasks[variant] { return await running.value }
        guard let release = catalog?.release(for: variant) else {
            runtimeDownloads[variant] = RuntimeDownload(error: Self.noCatalogMessage)
            return false
        }
        if dryRun {
            add("[dry-run] would download \(release.url.absoluteString) into \(paths.runtimeDir(variant).path)")
            return false
        }
        guard await ensureRosetta(for: variant) else {
            runtimeDownloads[variant] = RuntimeDownload(error: Self.rosettaMissingMessage)
            return false
        }
        runtimeDownloads[variant] = RuntimeDownload(phase: .downloading(received: 0, total: release.size))
        var installer = RuntimeInstaller(paths: paths)
        installer.macOS = macOS
        let task = Task { [weak self] () -> Bool in
            do {
                try await installer.install(variant, release: release) { phase in
                    Task { @MainActor in self?.runtimeDownloads[variant]?.phase = phase }
                }
                return true
            } catch {
                if !(error is CancellationError) { self?.add("Runtime \(variant.rawValue): \(error)") }
                return false
            }
        }
        runtimeTasks[variant] = task
        let installed = await task.value
        runtimeTasks[variant] = nil
        let failed = !installed && !task.isCancelled
        runtimeDownloads[variant] = failed ? RuntimeDownload(error: Self.downloadFailedMessage) : nil
        refreshRuntimes()
        refreshRuntimeSizes()
        if installed { clearPendingRuntime(variant) }
        return installed
    }

    func cancelRuntimeDownload(_ variant: WineVariant) { runtimeTasks[variant]?.cancel() }

    func removeRuntime(_ variant: WineVariant) {
        guard !dryRun else {
            add("[dry-run] would remove \(paths.runtimeDir(variant).path)")
            return
        }
        let store = runtimeStore
        Task {
            do {
                try await Task.detached(priority: .userInitiated) { try store.remove(variant) }.value
            } catch {
                add("Could not remove the \(variant.rawValue) runtime: \(error)")
            }
            refreshRuntimes()
            refreshRuntimeSizes()
        }
    }

    /// Settings' default runtime; one that is not installed is downloaded.
    func chooseDefaultVariant(_ variant: WineVariant) {
        guard variant != settings.defaultVariant, isSupported(variant) else { return }
        settings.defaultVariant = variant
        saveSettings()
        if !isInstalled(variant) { Task { await downloadRuntime(variant) } }
    }

    static var noCatalogMessage: String {
        L("This copy of Gluon cannot download it. Download Gluon again and replace this copy.")
    }

    private static var rosettaMissingMessage: String {
        L("Rosetta did not install, and this runtime needs it. Try again and enter your Mac password when asked.")
    }

    private static var downloadFailedMessage: String {
        L("The download did not finish. Check your internet connection and try again.")
    }
}
