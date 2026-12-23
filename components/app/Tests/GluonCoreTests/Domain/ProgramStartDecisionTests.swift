import XCTest
import GluonKit
@testable import GluonCore

final class ProgramStartDecisionTests: XCTestCase {
    private func decide(_ variant: WineVariant = .arm64, installed: Bool = true, prefix: WineVariant? = .arm64,
                        server: Bool = false, options: WineVariant? = nil) -> ProgramStartDecision {
        ProgramStartDecision.decide(variant: variant, installed: installed, prefixVariant: prefix,
                                    serverRunning: server, launchOptionsVariant: options)
    }

    func testAProgramStartsOnTheGamesInstalledRuntime() {
        XCTAssertEqual(decide(), .start)
    }

    func testAMissingRuntimeIsOfferedBeforeAnythingElse() {
        XCTAssertEqual(decide(installed: false, prefix: .cx, server: true), .needsRuntime(.arm64))
    }

    func testARunningServerOfAnotherVariantRefusesTheStart() {
        XCTAssertEqual(decide(prefix: .cx, server: true), .refuseWhileRunning(running: .cx, wanted: .arm64))
    }

    func testAPrefixOfAnotherVariantWaitsForAStartOfTheGameToSwitchIt() {
        XCTAssertEqual(decide(prefix: .cx, server: false), .needsGameStart(wanted: .arm64))
    }

    func testAStartOfTheGameIsNotAskedForWhenItsLaunchOptionsPutItOnTheOtherVariant() {
        XCTAssertEqual(decide(prefix: .cx, options: .cx), .heldByLaunchOptions(running: .cx))
        XCTAssertEqual(decide(prefix: .cx, server: true, options: .cx),
                       .refuseWhileRunning(running: .cx, wanted: .arm64))
        XCTAssertEqual(decide(.cx, prefix: .cx, options: .cx), .start, "the user chose what the options name")
        XCTAssertEqual(decide(prefix: .cx, options: .arm64), .needsGameStart(wanted: .arm64),
                       "another run moved the prefix since; a start moves it back")
    }

    func testARunningServerOnTheSameVariantIsFineAndAnUnreadableMarkerIsTheLaunchersToReport() {
        XCTAssertEqual(decide(prefix: .arm64, server: true), .start)
        XCTAssertEqual(decide(prefix: nil, server: true), .start)
    }
}
