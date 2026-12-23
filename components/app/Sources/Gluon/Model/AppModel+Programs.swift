import AppKit
import GluonCore
import GluonKit

/// Opening another program in a game's Windows from Home (ADR 0069): what the game's prefix lists, and the start.
extension AppModel {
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
    /// game runs on has to be installed, and the game's prefix has to be that runtime's (`ProgramStartDecision`). The
    /// file is looked up in the prefix that is active now, whenever the menu was last filled.
    func openProgram(_ choice: ProgramChoice, appId: String, gameName: String) {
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
                                                   serverRunning: prefix.hasLiveServer(),
                                                   launchOptionsVariant: gameStates[appId]?
                                                       .launchOptionsVariant)
        switch decision {
        case .needsRuntime(let needed):
            presented = .programNeedsRuntime(ProgramRuntimeOffer(gameName: gameName, variant: needed))
        case let .refuseWhileRunning(running, wanted):
            homeNote = L("Close %@ first. It runs on %@, and this program would use %@.", gameName, running.title,
                         wanted.title)
        case .needsGameStart(let wanted):
            homeNote = L("Start %@ from Steam once so its Windows switches to %@, then open the program again.",
                         gameName, wanted.title)
        case .heldByLaunchOptions(let running):
            homeNote = L("""
                %@ last ran on %@ because of its launch options in Steam. Remove the GLUON_ variables from them and \
                start it from Steam once, then open the program again.
                """, gameName, running.title)
        case .start:
            guard let file = PrefixProgramFinder(prefix: URL(fileURLWithPath: prefix.path)).file(of: choice) else {
                homeNote = L("%@ is not in the Windows %@ uses now.", choice.title, gameName)
                refreshPrograms()
                return
            }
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
        let log = programLauncher.logFile(appId: failure.appId)
        if FileManager.default.fileExists(atPath: log.path) {
            NSWorkspace.shared.activateFileViewerSelecting([log])
        } else {
            NSWorkspace.shared.open(paths.appSupport)
        }
    }

    /// Close or "Show log" on the program failure dialog.
    func closeProgramFailure(_ failure: ProgramFailure) { closeOffer(.programFailed(failure)) }
}
