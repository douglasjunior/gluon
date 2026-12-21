import AppKit
import GluonCore
import GluonKit

/// Opening another program in a game's Windows from Home (ADR 0069): what the game's prefix lists, and the start.
extension AppModel {
    /// A game that ran has a prefix; one that never did has none, and Home offers nothing for it.
    func hasPrefix(_ appId: String) -> Bool { gamesWithPrefix.contains(appId) }

    /// Home offered something for a game whose Windows is gone since it was read: says so and reads again.
    func noteMissingWindows(_ gameName: String) {
        homeNote = L("%@ has no Windows yet. Start the game from Steam once.", gameName)
        refreshPrograms()
    }

    /// Looks for every game's prefix, then reads their programs off the main thread: a prefix holds many folders.
    func refreshPrograms() {
        var prefixes: [String: String] = [:]
        for game in games { prefixes[game.id] = prefix(of: game.id)?.prefix.path }
        gamesWithPrefix = Set(prefixes.keys)
        programScan?.cancel()
        programScan = Task {
            let found = await Task.detached(priority: .utility) {
                prefixes.mapValues { PrefixProgramFinder(prefix: URL(fileURLWithPath: $0)).programs() }
            }.value
            guard !Task.isCancelled else { return }
            programs = found
        }
    }

    /// Opens a listed program or a file the user picked in the game's Windows. Checks come first: the runtime the
    /// game runs on has to be installed, and a running Wine server of the prefix must be on that runtime
    /// (`ProgramStartDecision`).
    func openProgram(_ file: URL, appId: String, gameName: String) {
        // The card's menu is disabled while a program of the game runs.
        guard !gamesWithProgramRunning.contains(appId) else { return }
        homeNote = nil
        guard let (installation, prefix) = prefix(of: appId) else {
            noteMissingWindows(gameName)
            return
        }
        let variant = effectiveVariant(of: appId)
        let decision = ProgramStartDecision.decide(variant: variant, installed: isInstalled(variant),
                                                   prefixVariant: prefix.activeVariant(),
                                                   serverRunning: prefix.hasLiveServer())
        switch decision {
        case .needsRuntime(let needed):
            presented = .programNeedsRuntime(ProgramRuntimeOffer(gameName: gameName, variant: needed))
        case let .refuseWhileRunning(running, wanted):
            homeNote = L("Close %@ first. It runs on %@, and this program would use %@.", gameName, running.title,
                         wanted.title)
        case .start:
            start(file, installation: installation, gameName: gameName, variant: variant)
        }
    }

    private var programLauncher: ProgramLauncher {
        ProgramLauncher(toolDir: paths.toolDir, appSupport: paths.appSupport)
    }

    private func start(_ file: URL, installation: GameInstallation, gameName: String, variant: WineVariant) {
        let title = PrefixProgram.title(ofFile: file)
        if dryRun {
            add("[dry-run] would open \(file.path) in \(gameName) (\(installation.appId), \(variant.rawValue))")
            return
        }
        add("Opening \(title) in \(gameName) (\(installation.appId), \(variant.rawValue))")
        gamesWithProgramRunning.insert(installation.appId)
        let launcher = programLauncher
        let environment = ProgramLauncher.environment(for: installation)
        Task {
            let outcome = await launcher.start(file, environment: environment)
            gamesWithProgramRunning.remove(installation.appId)
            add("\(title) \(outcome.logDescription)")
            if let failure = ProgramFailure.of(outcome, appId: installation.appId, title: title) {
                queueOffer(.programFailed(failure))
            }
        }
    }

    /// Where the file picker for "Other program..." opens: the game's `C:` drive.
    func programPickerFolder(appId: String) -> URL? {
        SteamLibrary(steamSupport: paths.steamSupport).installation(ofAppID: appId).map {
            URL(fileURLWithPath: PrefixSlots.driveC(of: PrefixSlots.activePrefix(in: $0.compatData.path)))
        }
    }

    /// The runtime offer's Download.
    func acceptProgramRuntime(_ offer: ProgramRuntimeOffer) {
        presented = nil
        Task { await downloadRuntime(offer.variant) }
    }

    /// The file of the last program's log, which "Show log" reveals.
    func showProgramLog(_ failure: ProgramFailure) {
        closeProgramFailure(failure)
        let log = programLauncher.logFile
        if FileManager.default.fileExists(atPath: log.path) {
            NSWorkspace.shared.activateFileViewerSelecting([log])
        } else {
            NSWorkspace.shared.open(paths.appSupport)
        }
    }
}
