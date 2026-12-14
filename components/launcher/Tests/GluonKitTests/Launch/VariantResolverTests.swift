import XCTest
@testable import GluonKit

final class VariantResolverTests: XCTestCase {
    var tmp = ""
    var support = ""
    private let new = OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)
    private let old = OperatingSystemVersion(majorVersion: 15, minorVersion: 4, patchVersion: 0)
    override func setUp() { tmp = makeTemp(); support = FileSystem.join(tmp, "support") }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    // MARK: Pure rule

    func testTheFirstChoiceThatIsSetWins() {
        typealias Choices = VariantResolver.Choices
        let all = Choices(variable: .arm64, game: .cx, quirk: .arm64, settings: .cx)
        XCTAssertTrue(VariantResolver.choose(all, macOS: new) == (.arm64, .variable))
        let gameFirst = Choices(game: .cx, quirk: .arm64, settings: .arm64)
        XCTAssertTrue(VariantResolver.choose(gameFirst, macOS: new) == (.cx, .game))
        XCTAssertTrue(VariantResolver.choose(Choices(quirk: .arm64, settings: .cx), macOS: new) == (.arm64, .quirk))
        XCTAssertTrue(VariantResolver.choose(Choices(settings: .arm64), macOS: new) == (.arm64, .settings))
        XCTAssertTrue(VariantResolver.choose(Choices(), macOS: new) == (WineVariant.fallback, .fallback))
        XCTAssertEqual(WineVariant.fallback, .cx)
    }

    func testAQuirkAndTheDefaultThatThisMacOSCannotRunAreSkipped() {
        typealias Choices = VariantResolver.Choices
        XCTAssertTrue(VariantResolver.choose(Choices(quirk: .arm64, settings: .cx), macOS: old) == (.cx, .settings))
        XCTAssertTrue(VariantResolver.choose(Choices(quirk: .arm64, settings: .arm64), macOS: old)
            == (.cx, .fallback))
        XCTAssertTrue(VariantResolver.choose(Choices(settings: .arm64), macOS: old) == (.cx, .fallback))
    }

    func testAVariantTheUserChoseIsKeptEvenWhenThisMacOSCannotRunIt() {
        typealias Choices = VariantResolver.Choices
        XCTAssertTrue(VariantResolver.choose(Choices(variable: .arm64), macOS: old) == (.arm64, .variable))
        XCTAssertTrue(VariantResolver.choose(Choices(game: .arm64), macOS: old) == (.arm64, .game))
    }

    // MARK: A game that needs Direct3D 12

    func testASuggestedVariantWithoutD3D12IsReplacedByOneThatHasIt() {
        typealias Choices = VariantResolver.Choices
        let cases: [(Choices, VariantResolver.Source)] = [
            (Choices(settings: .arm64, needsD3D12: true), .settings),
            (Choices(quirk: .arm64, settings: .arm64, needsD3D12: true), .quirk),
            (Choices(needsD3D12: true), .fallback)
        ]
        for (choices, from) in cases.dropLast() {
            XCTAssertTrue(VariantResolver.choose(choices, macOS: new) == (.cx, .needsD3D12(from: from)))
        }
        XCTAssertTrue(VariantResolver.choose(cases[2].0, macOS: new) == (.cx, .fallback), "cx already has it")
        XCTAssertTrue(VariantResolver.choose(Choices(settings: .arm64), macOS: new) == (.arm64, .settings),
                      "a game that does not need it keeps the pick")
        XCTAssertTrue(VariantResolver.choose(Choices(settings: .cx, needsD3D12: true), macOS: new) == (.cx, .settings))
    }

    func testAnExplicitChoiceIsNeverReplacedForD3D12() {
        typealias Choices = VariantResolver.Choices
        XCTAssertTrue(VariantResolver.choose(Choices(variable: .arm64, needsD3D12: true), macOS: new)
            == (.arm64, .variable))
        XCTAssertTrue(VariantResolver.choose(Choices(game: .arm64, settings: .cx, needsD3D12: true), macOS: new)
            == (.arm64, .game))
        XCTAssertFalse(VariantResolver.Source.needsD3D12(from: .quirk).isUsersWord)
    }

    func testTheReplacementMustRunOnThisMacOSOrNoneIsLeftAndTheLauncherSaysSo() {
        let choices = VariantResolver.Choices(settings: .arm64, needsD3D12: true)
        // No runtime that has Direct3D 12 runs here (a test-only scenario: today cx runs wherever arm64 does).
        let picked = VariantResolver.choose(choices, macOS: new, candidates: [.arm64])
        XCTAssertTrue(picked == (.arm64, .settings))
        XCTAssertThrowsError(try VariantResolver.requireD3D12(picked.variant, source: picked.source, needsD3D12: true,
                                                              macOS: new)) { error in
            XCTAssertEqual(error as? VariantResolver.Failure, .noD3D12Runtime(.arm64, source: .settings, macOS: "26"))
            XCTAssertEqual("\(error)", "the game needs Direct3D 12, which the arm64 runtime (chosen by the default "
                           + "variant in settings.json) does not have, and no runtime that has it runs on macOS 26")
        }
        XCTAssertNoThrow(try VariantResolver.requireD3D12(.arm64, source: .variable, needsD3D12: true, macOS: new))
        XCTAssertNoThrow(try VariantResolver.requireD3D12(.arm64, source: .settings, needsD3D12: false, macOS: new))
    }

    func testTheSourceNamesTheReasonAndTheRuleItReplaced() {
        XCTAssertEqual(VariantResolver.Source.needsD3D12(from: .settings).description,
                       "the game's need for Direct3D 12, in place of the default variant in settings.json")
        XCTAssertEqual(VariantResolver.Source.needsD3D12(from: .quirk).pendingReason, .needsD3D12)
        XCTAssertEqual(VariantResolver.Source.quirk.pendingReason, .variantChosen)
    }

    func testTheVariableIsCaseInsensitiveAndAnUnknownNameIsIgnoredWithANotice() {
        var notices: [String] = []
        XCTAssertEqual(VariantResolver.variable(env: ["GLUON_VARIANT": "ARM64"], notices: &notices), .arm64)
        XCTAssertNil(VariantResolver.variable(env: ["GLUON_VARIANT": ""], notices: &notices))
        XCTAssertEqual(notices, [])
        XCTAssertNil(VariantResolver.variable(env: ["GLUON_VARIANT": "upstream"], notices: &notices))
        XCTAssertEqual(notices, ["gluon: GLUON_VARIANT=upstream is not a variant (cx, arm64), ignoring it\n"])
    }

    // MARK: Reading the choices

    @discardableResult
    private func install(_ variant: WineVariant, at dir: String? = nil) -> String {
        let root = dir ?? GluonLayout(appSupport: support).runtimeDir(variant)
        write(FileSystem.join(root, "share/gluon/variant"), variant.rawValue + "\n")
        return root
    }

    private func resolve(_ env: [String: String], needsD3D12: Bool = false, macOS: OperatingSystemVersion? = nil) throws
        -> VariantResolver.Resolution {
        try VariantResolver.resolve(env: env, appSupport: support, needsD3D12: needsD3D12,
                                    ops: Ops(macOS: macOS ?? new, stderr: { _ in }))
    }

    private func saveGame(_ appId: String, variant: WineVariant) {
        var state = GameState()
        state.variant = variant
        try! state.save(appSupport: support, appId: appId, ops: testOps(stderr: { _ in }))
    }

    private func saveSettings(defaultVariant: WineVariant) {
        var settings = GluonSettings()
        settings.defaultVariant = defaultVariant
        write(FileSystem.join(support, GluonSettings.fileName),
              String(decoding: try! JSONEncoder().encode(settings), as: UTF8.self))
    }

    func testTheRuntimeOfTheChosenVariantIsInGluonsLayout() throws {
        let cx = install(.cx)
        XCTAssertEqual(try resolve([:]), .init(variant: .cx, source: .fallback, runtime: cx, isInstalled: true))
        XCTAssertEqual(cx, FileSystem.join(support, "runtimes/cx"))
    }

    func testTheGamesChoiceBeatsItsQuirkAndTheDefault() throws {
        saveSettings(defaultVariant: .arm64)
        XCTAssertEqual(try resolve(["SteamAppId": "70"]).source, .settings)
        XCTAssertEqual(try resolve(["SteamAppId": "312660"]).variant, .arm64)
        XCTAssertEqual(try resolve(["SteamAppId": "312660"]).source, .quirk)
        saveGame("312660", variant: .cx)
        XCTAssertEqual(try resolve(["SteamAppId": "312660"]).variant, .cx)
        XCTAssertEqual(try resolve(["SteamAppId": "312660"]).source, .game)
        XCTAssertEqual(try resolve(["SteamAppId": "312660", "GLUON_VARIANT": "arm64"]).source, .variable)
    }

    func testQuirksOffDropsOnlyTheQuirksChoice() throws {
        XCTAssertEqual(try resolve(["SteamAppId": "312660", "GLUON_NO_QUIRKS": "1"]).source, .fallback)
        saveGame("312660", variant: .arm64)
        XCTAssertEqual(try resolve(["SteamAppId": "312660", "GLUON_NO_QUIRKS": "1"]).source, .game)
    }

    func testAVariantWithoutItsRuntimeIsNotInstalled() throws {
        let resolution = try resolve(["GLUON_VARIANT": "arm64"])
        XCTAssertEqual(resolution.runtime, FileSystem.join(support, "runtimes/arm64"))
        XCTAssertFalse(resolution.isInstalled)
        // a runtime folder whose marker names another variant is not this variant's runtime
        install(.cx, at: resolution.runtime)
        XCTAssertFalse(try resolve(["GLUON_VARIANT": "arm64"]).isInstalled)
    }

    func testAnExplicitRuntimeRootWinsAndNamesItsVariant() throws {
        let dev = install(.arm64, at: FileSystem.join(tmp, "dist/runtimes/arm64"))
        saveGame("312660", variant: .cx)
        let resolution = try resolve(["GLUON_RUNTIME_ROOT": dev, "GLUON_VARIANT": "cx", "SteamAppId": "312660"])
        XCTAssertEqual(resolution, .init(variant: .arm64, source: .runtimeRoot, runtime: dev, isInstalled: true))
    }

    func testARuntimeRootWithoutAMarkerIsAnError() {
        let empty = FileSystem.join(tmp, "empty")
        mkdir(empty)
        XCTAssertThrowsError(try resolve(["GLUON_RUNTIME_ROOT": empty])) { error in
            XCTAssertEqual(error as? VariantResolver.Failure, .notARuntime(empty))
        }
    }

    func testTheLauncherPutsAGameThatNeedsD3D12OnCxUnlessTheUserChoseOtherwise() throws {
        saveSettings(defaultVariant: .arm64)
        XCTAssertEqual(try resolve(["SteamAppId": "70"], needsD3D12: true).variant, .cx)
        XCTAssertEqual(try resolve(["SteamAppId": "70"], needsD3D12: true).source, .needsD3D12(from: .settings))
        XCTAssertEqual(try resolve(["SteamAppId": "312660"], needsD3D12: true).source, .needsD3D12(from: .quirk))
        XCTAssertEqual(try resolve(["SteamAppId": "70"], needsD3D12: false).variant, .arm64)
        XCTAssertEqual(try resolve(["SteamAppId": "70", "GLUON_VARIANT": "arm64"], needsD3D12: true).variant, .arm64)
        saveGame("70", variant: .arm64)
        XCTAssertEqual(try resolve(["SteamAppId": "70"], needsD3D12: true).source, .game)
        let dev = install(.arm64, at: FileSystem.join(tmp, "dev"))
        XCTAssertEqual(try resolve(["GLUON_RUNTIME_ROOT": dev], needsD3D12: true).source, .runtimeRoot)
    }

    func testAnUnsupportedQuirkOrDefaultFallsThroughInTheLauncher() throws {
        install(.cx)
        XCTAssertEqual(try resolve(["SteamAppId": "312660"], macOS: old).source, .fallback)
        saveSettings(defaultVariant: .arm64)
        XCTAssertEqual(try resolve(["SteamAppId": "70"], macOS: old).variant, .cx)
        XCTAssertEqual(try resolve(["SteamAppId": "70"], macOS: new).variant, .arm64)
    }

    func testAnExplicitVariantThisMacOSCannotRunStopsTheLaunch() throws {
        install(.arm64)
        saveGame("70", variant: .arm64)
        let dev = install(.arm64, at: FileSystem.join(tmp, "dev"))
        let cases: [([String: String], VariantResolver.Source)] = [
            (["GLUON_VARIANT": "arm64"], .variable),
            (["SteamAppId": "70"], .game),
            (["GLUON_RUNTIME_ROOT": dev], .runtimeRoot)
        ]
        for (env, source) in cases {
            XCTAssertThrowsError(try resolve(env, macOS: old)) { error in
                XCTAssertEqual(error as? VariantResolver.Failure, .needsNewerMacOS(.arm64, source: source, macOS: "15.4"))
            }
        }
        XCTAssertEqual(VariantResolver.Failure.needsNewerMacOS(.arm64, source: .variable, macOS: "15.4").description,
                       "the arm64 runtime (chosen by GLUON_VARIANT) needs macOS 26 or later, and this Mac has "
                           + "macOS 15.4")
    }

    // MARK: What the app shows

    func testTheEffectiveVariantFollowsTheRulesBelowTheEnvironment() {
        var game = GameState()
        var settings = GluonSettings()
        XCTAssertEqual(VariantResolver.effective(appId: "70", game: game, settings: settings, macOS: new),
                       WineVariant.fallback)
        settings.defaultVariant = .arm64
        XCTAssertEqual(VariantResolver.effective(appId: "70", game: game, settings: settings, macOS: new), .arm64)
        XCTAssertEqual(VariantResolver.defaultFor(appId: "70", needsD3D12: false, settings: settings, macOS: new), .arm64)
        game.variant = .cx
        XCTAssertEqual(VariantResolver.effective(appId: "70", game: game, settings: settings, macOS: new), .cx)
        XCTAssertEqual(VariantResolver.defaultFor(appId: "70", needsD3D12: false, settings: settings, macOS: new), .arm64)
    }

    func testTheAppFollowsTheRecordedNeedForD3D12LikeTheLauncher() {
        var settings = GluonSettings()
        settings.defaultVariant = .arm64
        var game = GameState()
        XCTAssertEqual(VariantResolver.effective(appId: "70", game: game, settings: settings, macOS: new), .arm64)
        game.needsD3D12 = true
        XCTAssertEqual(VariantResolver.effective(appId: "70", game: game, settings: settings, macOS: new), .cx)
        XCTAssertEqual(VariantResolver.defaultFor(appId: "70", needsD3D12: true, settings: settings, macOS: new), .cx)
        XCTAssertEqual(VariantResolver.defaultFor(appId: "70", needsD3D12: false, settings: settings, macOS: new), .arm64)
        game.variant = .arm64
        XCTAssertEqual(VariantResolver.effective(appId: "70", game: game, settings: settings, macOS: new), .arm64,
                       "the user's choice stays")
    }

    func testTheAppSkipsWhatTheLauncherSkips() {
        var settings = GluonSettings()
        settings.defaultVariant = .arm64
        var game = GameState()
        XCTAssertEqual(VariantResolver.effective(appId: "312660", game: game, settings: settings, macOS: old), .cx)
        XCTAssertEqual(VariantResolver.defaultFor(appId: "312660", needsD3D12: false, settings: settings, macOS: old), .cx)
        game.variant = .arm64
        XCTAssertEqual(VariantResolver.effective(appId: "312660", game: game, settings: settings, macOS: old), .arm64)
    }

    func testAQuirkBeatsTheDefaultButNotTheGamesChoice() {
        var settings = GluonSettings()
        settings.defaultVariant = .cx
        XCTAssertEqual(VariantResolver.defaultFor(appId: "312660", needsD3D12: false, settings: settings, macOS: new), .arm64)
        var game = GameState()
        XCTAssertEqual(VariantResolver.effective(appId: "312660", game: game, settings: settings, macOS: new), .arm64)
        game.variant = .cx
        XCTAssertEqual(VariantResolver.effective(appId: "312660", game: game, settings: settings, macOS: new), .cx)
    }

    func testTheLauncherChoosesWhatTheAppShows() throws {
        saveSettings(defaultVariant: .cx)
        saveGame("70", variant: .arm64)
        var settings = GluonSettings()
        settings.defaultVariant = .cx
        var game = GameState()
        game.variant = .arm64
        for (appId, state) in [("70", game), ("312660", GameState()), ("5", GameState())] {
            XCTAssertEqual(try resolve(["SteamAppId": appId]).variant,
                           VariantResolver.effective(appId: appId, game: state, settings: settings, macOS: new))
        }
    }

    func testTheMarkerOfAnInstalledRuntime() {
        XCTAssertNil(RuntimeMarker.read(at: FileSystem.join(tmp, "none")))
        XCTAssertEqual(RuntimeMarker.read(at: install(.arm64))?.variant, .arm64)
        write(FileSystem.join(tmp, "odd/share/gluon/variant"), "upstream\n")
        XCTAssertNil(RuntimeMarker.read(at: FileSystem.join(tmp, "odd")))
    }
}
