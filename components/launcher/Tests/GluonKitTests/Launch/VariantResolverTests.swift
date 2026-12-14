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

    private func resolve(_ env: [String: String], macOS: OperatingSystemVersion? = nil) throws
        -> VariantResolver.Resolution {
        try VariantResolver.resolve(env: env, appSupport: support, ops: Ops(macOS: macOS ?? new, stderr: { _ in }))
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
        XCTAssertEqual(VariantResolver.defaultFor(appId: "70", settings: settings, macOS: new), .arm64)
        game.variant = .cx
        XCTAssertEqual(VariantResolver.effective(appId: "70", game: game, settings: settings, macOS: new), .cx)
        XCTAssertEqual(VariantResolver.defaultFor(appId: "70", settings: settings, macOS: new), .arm64)
    }

    func testTheAppSkipsWhatTheLauncherSkips() {
        var settings = GluonSettings()
        settings.defaultVariant = .arm64
        var game = GameState()
        XCTAssertEqual(VariantResolver.effective(appId: "312660", game: game, settings: settings, macOS: old), .cx)
        XCTAssertEqual(VariantResolver.defaultFor(appId: "312660", settings: settings, macOS: old), .cx)
        game.variant = .arm64
        XCTAssertEqual(VariantResolver.effective(appId: "312660", game: game, settings: settings, macOS: old), .arm64)
    }

    func testAQuirkBeatsTheDefaultButNotTheGamesChoice() {
        var settings = GluonSettings()
        settings.defaultVariant = .cx
        XCTAssertEqual(VariantResolver.defaultFor(appId: "312660", settings: settings, macOS: new), .arm64)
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
