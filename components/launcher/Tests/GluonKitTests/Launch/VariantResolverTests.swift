import XCTest
@testable import GluonKit

final class VariantResolverTests: XCTestCase {
    var tmp = ""
    var support = ""
    override func setUp() { tmp = makeTemp(); support = FileSystem.join(tmp, "support") }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    // MARK: Pure rule

    func testTheFirstChoiceThatIsSetWins() {
        typealias Choices = VariantResolver.Choices
        let all = Choices(variable: .arm64, game: .cx, quirk: .arm64, settings: .cx)
        XCTAssertTrue(VariantResolver.choose(all) == (.arm64, .variable))
        XCTAssertTrue(VariantResolver.choose(Choices(game: .cx, quirk: .arm64, settings: .arm64)) == (.cx, .game))
        XCTAssertTrue(VariantResolver.choose(Choices(quirk: .arm64, settings: .cx)) == (.arm64, .quirk))
        XCTAssertTrue(VariantResolver.choose(Choices(settings: .arm64)) == (.arm64, .settings))
        XCTAssertTrue(VariantResolver.choose(Choices()) == (WineVariant.fallback, .fallback))
        XCTAssertEqual(WineVariant.fallback, .cx)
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

    private func resolve(_ env: [String: String]) throws -> VariantResolver.Resolution {
        try VariantResolver.resolve(env: env, appSupport: support, ops: Ops(stderr: { _ in }))
    }

    private func saveGame(_ appId: String, variant: WineVariant) {
        var state = GameState()
        state.variant = variant
        try! state.save(appSupport: support, appId: appId, ops: Ops(stderr: { _ in }))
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

    // MARK: What the app shows

    func testTheEffectiveVariantFollowsTheRulesBelowTheEnvironment() {
        var game = GameState()
        var settings = GluonSettings()
        XCTAssertEqual(VariantResolver.effective(appId: "70", game: game, settings: settings), WineVariant.fallback)
        settings.defaultVariant = .arm64
        XCTAssertEqual(VariantResolver.effective(appId: "70", game: game, settings: settings), .arm64)
        XCTAssertEqual(VariantResolver.defaultFor(appId: "70", settings: settings), .arm64)
        game.variant = .cx
        XCTAssertEqual(VariantResolver.effective(appId: "70", game: game, settings: settings), .cx)
        XCTAssertEqual(VariantResolver.defaultFor(appId: "70", settings: settings), .arm64)
    }

    func testAQuirkBeatsTheDefaultButNotTheGamesChoice() {
        var settings = GluonSettings()
        settings.defaultVariant = .cx
        XCTAssertEqual(VariantResolver.defaultFor(appId: "312660", settings: settings), .arm64)
        var game = GameState()
        XCTAssertEqual(VariantResolver.effective(appId: "312660", game: game, settings: settings), .arm64)
        game.variant = .cx
        XCTAssertEqual(VariantResolver.effective(appId: "312660", game: game, settings: settings), .cx)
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
                           VariantResolver.effective(appId: appId, game: state, settings: settings))
        }
    }

    func testTheMarkerOfAnInstalledRuntime() {
        XCTAssertNil(RuntimeMarker.read(at: FileSystem.join(tmp, "none")))
        XCTAssertEqual(RuntimeMarker.read(at: install(.arm64))?.variant, .arm64)
        write(FileSystem.join(tmp, "odd/share/gluon/variant"), "upstream\n")
        XCTAssertNil(RuntimeMarker.read(at: FileSystem.join(tmp, "odd")))
    }
}
