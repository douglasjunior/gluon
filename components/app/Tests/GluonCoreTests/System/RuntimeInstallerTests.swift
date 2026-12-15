import XCTest
import GluonKit
@testable import GluonCore

/// RuntimeStore and RuntimeInstaller against a temp home, a fake download and a fake (or real, xz) tar.
final class RuntimeInstallerTests: XCTestCase {
    private let fm = FileManager.default
    private var home = URL(fileURLWithPath: "/")
    private var paths: Paths { Paths(home: home) }
    private let archive = Data("pretend this is a runtime archive".utf8)
    private let newHash = String(repeating: "1", count: 64)
    private let oldHash = String(repeating: "0", count: 64)

    override func setUpWithError() throws {
        home = fm.temporaryDirectory.appendingPathComponent("gluon-runtimes-" + UUID().uuidString)
            .resolvingSymlinksInPath()
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDown() { try? fm.removeItem(at: home) }

    private func write(_ text: String, _ url: URL) throws {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    /// A runtime folder as a release unpacks it, marked with its variant and hash, with its Wine loader and `file`.
    private func makeRuntime(at dir: URL, variant: String, hash: String?, file: String = "bin/wine") throws {
        try write(variant + "\n", dir.appendingPathComponent("share/gluon/variant"))
        if let hash { try write(hash + "\n", dir.appendingPathComponent("share/gluon/runtime-hash")) }
        try write("loader", dir.appendingPathComponent("bin/wine"))
        try write("binary", dir.appendingPathComponent(file))
    }

    private func release(sha256: String? = nil, size: Int64? = nil,
                         runtimeFormat: Int = RuntimeMarker.format) -> RuntimeRelease {
        RuntimeRelease(hash: newHash, url: URL(string: "https://example.invalid/gluon-runtime-arm64.tar.xz")!,
                       sha256: sha256 ?? Hashing.sha256Hex(archive), size: size ?? Int64(archive.count),
                       runtimeFormat: runtimeFormat)
    }

    /// An installer whose download writes `archive` and whose unpack builds `runtime/` with the given marker.
    private func installer(variant: String = "arm64", hash: String? = nil) -> RuntimeInstaller {
        var installer = testInstaller(paths: paths)
        installer.macOS = OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)
        let data = archive
        installer.download = { _, file, progress in
            progress(Int64(data.count) / 2)
            try data.write(to: file)
            progress(Int64(data.count))
        }
        let hash = hash ?? newHash
        installer.unpack = { [self] _, folder in
            try makeRuntime(at: folder.appendingPathComponent("runtime"), variant: variant, hash: hash,
                            file: "bin/new")
        }
        return installer
    }

    private var leftovers: [String] {
        ((try? fm.contentsOfDirectory(atPath: paths.runtimesDir.path)) ?? []).filter { $0.hasPrefix(".") }
    }

    // MARK: Store

    func testTheStoreReadsTheMarkers() throws {
        let store = RuntimeStore(paths: paths)
        XCTAssertNil(store.installed(.cx))
        try makeRuntime(at: paths.runtimeDir(.cx), variant: "cx", hash: oldHash)
        try makeRuntime(at: paths.runtimeDir(.arm64), variant: "cx", hash: nil)   // the wrong runtime in the folder
        XCTAssertEqual(store.installed(.cx), InstalledRuntime(variant: .cx, hash: oldHash, isLinked: false))
        XCTAssertNil(store.installed(.arm64))
        XCTAssertEqual(store.installedRuntimes().map(\.variant), [.cx])
        XCTAssertGreaterThan(store.diskUsage(of: .cx) ?? 0, 0)
        try store.remove(.cx)
        XCTAssertFalse(paths.runtimeDir(.cx).entryExists)
    }

    func testARuntimeAGameRunsOnIsNotRemoved() throws {
        let store = RuntimeStore(paths: paths)
        try makeRuntime(at: paths.runtimeDir(.cx), variant: "cx", hash: oldHash)
        var game: RuntimeLock? = try RuntimeLock(runtime: paths.runtimeDir(.cx).path, mode: .shared)
        XCTAssertThrowsError(try store.remove(.cx)) { error in
            XCTAssertEqual(error as? RuntimeInstallFailure, .inUse(.cx))
        }
        XCTAssertNotNil(store.installed(.cx))
        withExtendedLifetime(game) {}
        game = nil
        try store.remove(.cx)
        XCTAssertNil(store.installed(.cx))
    }

    func testLinkingADevelopmentRuntime() throws {
        let store = RuntimeStore(paths: paths)
        let built = home.appendingPathComponent("dist/runtimes/arm64")
        try makeRuntime(at: built, variant: "arm64", hash: nil)
        try makeRuntime(at: paths.runtimeDir(.arm64), variant: "arm64", hash: oldHash)
        try store.link(.arm64, to: built)
        XCTAssertEqual(paths.runtimeDir(.arm64).symlinkDestination, built.path)
        XCTAssertEqual(store.installed(.arm64)?.isLinked, true)
        XCTAssertNil(store.diskUsage(of: .arm64), "a linked runtime's files belong to the checkout")
        XCTAssertThrowsError(try store.link(.cx, to: built), "the marker names arm64")
        try store.remove(.arm64)
        XCTAssertTrue(built.isExistingDirectory, "removing a link keeps the checkout's runtime")
    }

    // MARK: Installer

    func testARuntimeThisMacOSCannotRunIsRefusedBeforeAnyDownload() async throws {
        var refused = installer()
        refused.macOS = OperatingSystemVersion(majorVersion: 15, minorVersion: 4, patchVersion: 0)
        var downloaded = false
        refused.download = { _, _, _ in downloaded = true }
        do {
            try await refused.install(.arm64, release: release())
            XCTFail("expected a refusal")
        } catch {
            XCTAssertEqual("\(error)", "the arm64 runtime needs macOS 26 or later, and this Mac has macOS 15.4")
        }
        XCTAssertFalse(downloaded)
        XCTAssertFalse(paths.runtimeDir(.arm64).entryExists)
    }

    func testInstallsAVerifiedRuntimeAndReportsProgress() async throws {
        final class Phases: @unchecked Sendable { var all: [RuntimeInstallPhase] = [] }
        let phases = Phases()
        try await installer().install(.arm64, release: release()) { phases.all.append($0) }
        let installed = try XCTUnwrap(RuntimeStore(paths: paths).installed(.arm64))
        XCTAssertEqual(installed.hash, newHash)
        XCTAssertTrue(paths.runtimeDir(.arm64).appendingPathComponent("bin/new").isRegularFile)
        let total = Int64(archive.count)
        XCTAssertEqual(phases.all, [.downloading(received: 0, total: total),
                                    .downloading(received: total / 2, total: total),
                                    .downloading(received: total, total: total), .verifying, .unpacking,
                                    .checkingSignature])
        XCTAssertEqual(leftovers, [])
    }

    func testAnUpdateReplacesTheOldRuntimeWhole() async throws {
        try makeRuntime(at: paths.runtimeDir(.arm64), variant: "arm64", hash: oldHash, file: "bin/old")
        try await installer().install(.arm64, release: release())
        XCTAssertFalse(paths.runtimeDir(.arm64).appendingPathComponent("bin/old").entryExists)
        XCTAssertTrue(paths.runtimeDir(.arm64).appendingPathComponent("bin/new").isRegularFile)
        XCTAssertEqual(leftovers, [])
    }

    func testADownloadReplacesADevelopmentLinkButNotWhatItPointsTo() async throws {
        let built = home.appendingPathComponent("dist/runtimes/arm64")
        try makeRuntime(at: built, variant: "arm64", hash: nil, file: "bin/dev")
        try RuntimeStore(paths: paths).link(.arm64, to: built)
        try await installer().install(.arm64, release: release())
        XCTAssertFalse(paths.runtimeDir(.arm64).isSymlink)
        XCTAssertTrue(paths.runtimeDir(.arm64).appendingPathComponent("bin/new").isRegularFile)
        XCTAssertTrue(built.appendingPathComponent("bin/dev").isRegularFile)
    }

    func testRefusesAnArchiveThatDoesNotMatchTheCatalog() async throws {
        try makeRuntime(at: paths.runtimeDir(.arm64), variant: "arm64", hash: oldHash, file: "bin/old")
        let wrong: [(RuntimeInstaller, RuntimeRelease)] = [
            (installer(), release(sha256: oldHash)),
            (installer(), release(size: 1)),
            (installer(variant: "cx"), release()),
            (installer(hash: oldHash), release()),
        ]
        let failures: [RuntimeInstallFailure] = [.checksumMismatch, .checksumMismatch,
                                                 .unpackFailed("the archive does not hold the arm64 runtime " + newHash),
                                                 .unpackFailed("the archive does not hold the arm64 runtime " + newHash)]
        for ((installer, release), failure) in zip(wrong, failures) {
            do {
                try await installer.install(.arm64, release: release)
                XCTFail("installed a runtime that does not match")
            } catch {
                XCTAssertEqual(error as? RuntimeInstallFailure, failure)
            }
            XCTAssertTrue(paths.runtimeDir(.arm64).appendingPathComponent("bin/old").isRegularFile,
                          "the installed runtime stays")
            XCTAssertEqual(leftovers, [])
        }
    }

    func testARuntimeThisGluonMustNotInstallIsRefusedBeforeAnyDownload() async throws {
        let refusals: [(RuntimeRelease, String?, RuntimeInstallFailure)] = [
            (release(runtimeFormat: RuntimeMarker.format + 1), testTeamID, .needsNewerGluon),
            (release(runtimeFormat: RuntimeMarker.format - 1), testTeamID, .runtimeTooOld),
            (release(), nil, .developmentCopy),
        ]
        for (release, team, failure) in refusals {
            var refused = installer()
            refused.signature.teamID = team
            final class Seen: @unchecked Sendable { var downloaded = false }
            let seen = Seen()
            refused.download = { _, _, _ in seen.downloaded = true }
            do {
                try await refused.install(.arm64, release: release)
                XCTFail("installed a runtime it must refuse")
            } catch {
                XCTAssertEqual(error as? RuntimeInstallFailure, failure)
            }
            XCTAssertFalse(seen.downloaded)
            XCTAssertFalse(paths.runtimeDir(.arm64).entryExists)
        }
    }

    func testTheUnpackedRuntimeIsCheckedAndOneNotSignedByTheTeamIsRefused() async throws {
        try makeRuntime(at: paths.runtimeDir(.arm64), variant: "arm64", hash: oldHash, file: "bin/old")
        final class Checked: @unchecked Sendable { var runtime: URL? }
        let checked = Checked()
        var untrusted = installer()
        untrusted.signature.run = { _, arguments in
            checked.runtime = URL(fileURLWithPath: arguments.last ?? "").deletingLastPathComponent()
                .deletingLastPathComponent()
            return ProcessResult(status: 3, output: "code failed to satisfy specified code requirement(s)",
                                 timedOut: false)
        }
        untrusted.unpack = { [self] _, folder in
            try makeRuntime(at: folder.appendingPathComponent("runtime"), variant: "arm64", hash: newHash,
                            file: "bin/wine")
        }
        do {
            try await untrusted.install(.arm64, release: release())
            XCTFail("installed a runtime that is not signed by the team")
        } catch {
            XCTAssertEqual(error as? RuntimeInstallFailure,
                           .untrusted("bin/wine: code failed to satisfy specified code requirement(s)"))
        }
        XCTAssertEqual(checked.runtime?.lastPathComponent, "runtime", "the staged runtime is checked, before the swap")
        XCTAssertTrue(paths.runtimeDir(.arm64).appendingPathComponent("bin/old").isRegularFile,
                      "the installed runtime stays")
        XCTAssertEqual(leftovers, [])
    }

    func testAFailedDownloadIsReportedAndLeavesNothing() async throws {
        var failing = installer()
        failing.download = { _, _, _ in throw URLError(.notConnectedToInternet) }
        do {
            try await failing.install(.arm64, release: release())
            XCTFail("a failed download installed something")
        } catch {
            guard case .network? = error as? RuntimeInstallFailure else { return XCTFail("\(error)") }
        }
        XCTAssertNil(RuntimeStore(paths: paths).installed(.arm64))
        XCTAssertEqual(leftovers, [])
    }

    func testTooLittleFreeSpaceStopsTheInstallBeforeTheDownload() async throws {
        var full = installer()
        full.freeSpace = { _ in 10 }
        var downloaded = false
        full.download = { _, _, _ in downloaded = true }
        do {
            try await full.install(.arm64, release: release())
            XCTFail("installed without the space it needs")
        } catch {
            XCTAssertEqual(error as? RuntimeInstallFailure,
                           .noSpace(needed: release().requiredDiskBytes, available: 10))
        }
        XCTAssertFalse(downloaded)
        XCTAssertEqual(leftovers, [])
        var unknown = installer()
        unknown.freeSpace = { _ in nil }
        try await unknown.install(.arm64, release: release())
        XCTAssertNotNil(RuntimeStore(paths: paths).installed(.arm64), "a volume that does not say is not refused")
    }

    func testARuntimeAGameRunsOnIsNotReplacedAndNoGameStartsDuringTheInstall() async throws {
        try makeRuntime(at: paths.runtimeDir(.arm64), variant: "arm64", hash: oldHash, file: "bin/old")
        var game: RuntimeLock? = try RuntimeLock(runtime: paths.runtimeDir(.arm64).path, mode: .shared)
        var downloaded = false
        var refused = installer()
        refused.download = { _, _, _ in downloaded = true }
        do {
            try await refused.install(.arm64, release: release())
            XCTFail("replaced a runtime a game runs on")
        } catch {
            XCTAssertEqual(error as? RuntimeInstallFailure, .inUse(.arm64))
        }
        XCTAssertFalse(downloaded)
        withExtendedLifetime(game) {}
        game = nil
        let runtime = paths.runtimeDir(.arm64).path
        var during = installer()
        let data = archive
        final class Seen: @unchecked Sendable { var gameRefused = false }
        let seen = Seen()
        during.download = { _, file, _ in
            seen.gameRefused = (try? RuntimeLock(runtime: runtime, mode: .shared)) == nil
            try data.write(to: file)
        }
        try await during.install(.arm64, release: release())
        XCTAssertTrue(seen.gameRefused, "the runtime is locked while it is replaced")
    }

    func testWorkFoldersLeftByAnInterruptedInstallOfTheSameRuntimeAreRemoved() async throws {
        let stale = paths.runtimesDir.appendingPathComponent(".install-arm64-stale")
        let other = paths.runtimesDir.appendingPathComponent(".install-cx-running")
        try write("x", stale.appendingPathComponent("runtime.tar.xz"))
        try write("x", other.appendingPathComponent("runtime.tar.xz"))
        XCTAssertEqual(paths.runtimeWorkDirs(.arm64).map(\.lastPathComponent), [stale.lastPathComponent])
        try await installer().install(.arm64, release: release())
        XCTAssertEqual(leftovers, [".install-cx-running"], "another runtime's install may still be running")
    }

    func testCancellingLeavesTheInstalledRuntime() async throws {
        try makeRuntime(at: paths.runtimeDir(.arm64), variant: "arm64", hash: oldHash, file: "bin/old")
        var slow = installer()
        slow.download = { _, _, _ in
            try await Task.sleep(nanoseconds: 10_000_000_000)
        }
        let task = Task { [slow, release = release()] in try await slow.install(.arm64, release: release) }
        try await Task.sleep(nanoseconds: 100_000_000)
        task.cancel()
        do {
            try await task.value
            XCTFail("a cancelled install finished")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        XCTAssertTrue(paths.runtimeDir(.arm64).appendingPathComponent("bin/old").isRegularFile)
        XCTAssertEqual(leftovers, [])
    }

    /// The published format, packed the way scripts/runtime-artifact.sh does, unpacked with the real system tar. The
    /// process PATH is emptied of any Homebrew directory by the installer itself, so no external compressor is used.
    func testTheRealUnpackReadsTheTarXzOfARuntimeFolder() async throws {
        let source = home.appendingPathComponent("source")
        try makeRuntime(at: source.appendingPathComponent("runtime"), variant: "arm64", hash: newHash)
        let tar = home.appendingPathComponent("runtime.\(RuntimeInstaller.archiveExtension)")
        let packed = try await ProcessRunner.run("/usr/bin/tar", ["-cJf", tar.path, "-C", source.path, "runtime"],
                                                 env: ["PATH": "/usr/bin:/bin"])
        XCTAssertTrue(packed.ok, packed.output)
        let data = try Data(contentsOf: tar)
        var real = testInstaller(paths: paths)
        real.download = { _, file, _ in try data.write(to: file) }
        let release = RuntimeRelease(hash: newHash, url: URL(string: "https://example.invalid/r.tar.xz")!,
                                     sha256: Hashing.sha256Hex(data), size: Int64(data.count))
        try await real.install(.arm64, release: release)
        XCTAssertEqual(RuntimeStore(paths: paths).installed(.arm64)?.hash, newHash)
    }
}
