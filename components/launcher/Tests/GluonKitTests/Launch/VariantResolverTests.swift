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

    // MARK: What the game requires

    func testASuggestedVariantWithoutWhatTheGameRequiresIsReplacedByOneThatHasIt() {
        typealias Choices = VariantResolver.Choices
        for requirement in [RuntimeRequirement.direct3D12, .d3dMetal] {
            let cases: [(Choices, VariantResolver.Source)] = [
                (Choices(settings: .arm64, requirement: requirement), .settings),
                (Choices(quirk: .arm64, settings: .arm64, requirement: requirement), .quirk)
            ]
            for (choices, from) in cases {
                XCTAssertTrue(VariantResolver.choose(choices, macOS: new) == (.cx, .required(requirement, from: from)))
            }
            XCTAssertTrue(VariantResolver.choose(Choices(requirement: requirement), macOS: new) == (.cx, .fallback),
                          "cx already has it")
            XCTAssertTrue(VariantResolver.choose(Choices(settings: .cx, requirement: requirement), macOS: new)
                == (.cx, .settings))
        }
        XCTAssertTrue(VariantResolver.choose(Choices(settings: .arm64), macOS: new) == (.arm64, .settings),
                      "a game that requires nothing keeps the pick")
    }

    func testAnExplicitChoiceIsNeverReplaced() {
        typealias Choices = VariantResolver.Choices
        XCTAssertTrue(VariantResolver.choose(Choices(variable: .arm64, requirement: .direct3D12), macOS: new)
            == (.arm64, .variable))
        XCTAssertTrue(VariantResolver.choose(Choices(game: .arm64, settings: .cx, requirement: .d3dMetal), macOS: new)
            == (.arm64, .game))
        XCTAssertFalse(VariantResolver.Source.required(.direct3D12, from: .quirk).isUsersWord)
    }

    func testARuntimeThatLacksWhatTheGameRequiresIsRefusedUnlessTheUserNamedIt() {
        XCTAssertThrowsError(try VariantResolver.requireSatisfied(.direct3D12, by: .arm64, source: .settings,
                                                                  macOS: new)) { error in
            XCTAssertEqual(error as? VariantResolver.Failure,
                           .noRuntimeSatisfies(.direct3D12, .arm64, source: .settings, macOS: "26"))
            XCTAssertEqual("\(error)", "the game needs Direct3D 12, which the arm64 runtime (chosen by the default "
                           + "variant in settings.json) does not have, and no runtime that has it runs on macOS 26")
        }
        XCTAssertThrowsError(try VariantResolver.requireSatisfied(.d3dMetal, by: .arm64, source: .fallback,
                                                                  macOS: new)) { error in
            XCTAssertTrue("\(error)".hasPrefix("the game needs D3DMetal, which the arm64 runtime"), "\(error)")
        }
        XCTAssertNoThrow(try VariantResolver.requireSatisfied(.direct3D12, by: .arm64, source: .variable, macOS: new))
        XCTAssertNoThrow(try VariantResolver.requireSatisfied(.none, by: .arm64, source: .settings, macOS: new))
        XCTAssertNoThrow(try VariantResolver.requireSatisfied(.d3dMetal, by: .cx, source: .settings, macOS: new))
    }

    func testTheSourceNamesTheRequirementAndTheRuleItReplaced() {
        XCTAssertEqual(VariantResolver.Source.required(.direct3D12, from: .settings).description,
                       "the game's need for Direct3D 12, in place of the default variant in settings.json")
        XCTAssertEqual(VariantResolver.Source.required(.d3dMetal, from: .quirk).description,
                       "the game's need for D3DMetal, in place of the game's quirk")
        XCTAssertEqual(VariantResolver.Source.required(.direct3D12, from: .quirk).pendingReason, .needsD3D12)
        XCTAssertEqual(VariantResolver.Source.required(.d3dMetal, from: .settings).pendingReason, .needsD3DMetal)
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

    private func resolve(_ env: [String: String], requirement: RuntimeRequirement = .none,
                         macOS: OperatingSystemVersion? = nil) throws -> VariantResolver.Resolution {
        try VariantResolver.resolve(env: env, appSupport: support, requirement: requirement,
                                    ops: testOps(macOS: macOS ?? new, stderr: { _ in }))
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

    func testTheLauncherPutsAGameThatRequiresD3D12OrD3DMetalOnCxUnlessTheUserChoseOtherwise() throws {
        saveSettings(defaultVariant: .arm64)
        XCTAssertEqual(try resolve(["SteamAppId": "70"], requirement: .direct3D12).variant, .cx)
        XCTAssertEqual(try resolve(["SteamAppId": "70"], requirement: .direct3D12).source,
                       .required(.direct3D12, from: .settings))
        XCTAssertEqual(try resolve(["SteamAppId": "70"], requirement: .d3dMetal).source,
                       .required(.d3dMetal, from: .settings))
        XCTAssertEqual(try resolve(["SteamAppId": "312660"], requirement: .direct3D12).source,
                       .required(.direct3D12, from: .quirk))
        XCTAssertEqual(try resolve(["SteamAppId": "70"]).variant, .arm64)
        XCTAssertEqual(try resolve(["SteamAppId": "70", "GLUON_VARIANT": "arm64"], requirement: .direct3D12).variant,
                       .arm64)
        saveGame("70", variant: .arm64)
        XCTAssertEqual(try resolve(["SteamAppId": "70"], requirement: .d3dMetal).source, .game)
        let dev = install(.arm64, at: FileSystem.join(tmp, "dev"))
        XCTAssertEqual(try resolve(["GLUON_RUNTIME_ROOT": dev], requirement: .direct3D12).source, .runtimeRoot)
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
        XCTAssertEqual(VariantResolver.defaultFor(appId: "70", requirement: .none, settings: settings, macOS: new), .arm64)
        game.variant = .cx
        XCTAssertEqual(VariantResolver.effective(appId: "70", game: game, settings: settings, macOS: new), .cx)
        XCTAssertEqual(VariantResolver.defaultFor(appId: "70", requirement: .none, settings: settings, macOS: new), .arm64)
    }

    func testTheAppFollowsTheRecordedRequirementLikeTheLauncher() {
        var settings = GluonSettings()
        settings.defaultVariant = .arm64
        var game = GameState()
        XCTAssertEqual(VariantResolver.effective(appId: "70", game: game, settings: settings, macOS: new), .arm64)
        game.lastStart = GameStart(requirement: .direct3D12, usesD3DMetal: true)
        XCTAssertEqual(VariantResolver.effective(appId: "70", game: game, settings: settings, macOS: new), .cx)
        game.lastStart = GameStart(requirement: .d3dMetal, usesD3DMetal: true)
        XCTAssertEqual(VariantResolver.effective(appId: "70", game: game, settings: settings, macOS: new), .cx)
        XCTAssertEqual(VariantResolver.defaultFor(appId: "70", requirement: .direct3D12, settings: settings, macOS: new), .cx)
        XCTAssertEqual(VariantResolver.defaultFor(appId: "70", requirement: .none, settings: settings, macOS: new), .arm64)
        game.variant = .arm64
        XCTAssertEqual(VariantResolver.effective(appId: "70", game: game, settings: settings, macOS: new), .arm64,
                       "the user's choice stays")
    }

    func testAQuirkThatSetsD3DMetalCountsBeforeTheGamesFirstStartAndTheRecordAfterIt() {
        var game = GameState()
        XCTAssertEqual(VariantResolver.requirement(appId: "292030", game: game), .d3dMetal)
        game.lastStart = GameStart(requirement: .none, usesD3DMetal: false)
        XCTAssertEqual(VariantResolver.requirement(appId: "292030", game: game), RuntimeRequirement.none,
                       "the launch options of that start kept D3DMetal off")
    }

    func testLaunchOptionsChoseTheRuntimeWhenTheEnvironmentNamedItOrChangedThePick() {
        var settings = GluonSettings()
        settings.defaultVariant = .cx
        func recorded(_ variant: WineVariant, _ source: VariantResolver.Source, appId: String = "70") -> WineVariant? {
            let resolution = VariantResolver.Resolution(variant: variant, source: source, runtime: "/r",
                                                        isInstalled: true)
            return VariantResolver.launchOptionsVariant(resolution, appId: appId, game: GameState(), settings: settings,
                                                        macOS: new)
        }
        XCTAssertNil(recorded(.cx, .settings))
        XCTAssertEqual(recorded(.arm64, .variable), .arm64)
        XCTAssertEqual(recorded(.cx, .variable), .cx, "it keeps deciding after the choice in Gluon.app changes")
        XCTAssertEqual(recorded(.arm64, .runtimeRoot), .arm64)
        XCTAssertEqual(recorded(.cx, .settings, appId: "312660"), .cx, "GLUON_NO_QUIRKS skipped the quirk's arm64")
    }

    func testTheAppSkipsWhatTheLauncherSkips() {
        var settings = GluonSettings()
        settings.defaultVariant = .arm64
        var game = GameState()
        XCTAssertEqual(VariantResolver.effective(appId: "312660", game: game, settings: settings, macOS: old), .cx)
        XCTAssertEqual(VariantResolver.defaultFor(appId: "312660", requirement: .none, settings: settings, macOS: old), .cx)
        game.variant = .arm64
        XCTAssertEqual(VariantResolver.effective(appId: "312660", game: game, settings: settings, macOS: old), .arm64)
    }

    func testAQuirkBeatsTheDefaultButNotTheGamesChoice() {
        var settings = GluonSettings()
        settings.defaultVariant = .cx
        XCTAssertEqual(VariantResolver.defaultFor(appId: "312660", requirement: .none, settings: settings, macOS: new), .arm64)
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
