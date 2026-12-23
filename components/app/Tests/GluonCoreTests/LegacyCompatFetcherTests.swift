import XCTest
import GluonKit
@testable import GluonCore

/// The fetch against a fake Valve CDN: a manifest and a package zip built in a temp folder, no network.
final class LegacyCompatFetcherTests: XCTestCase {
    private let fileManager = FileManager.default
    private var tmp = URL(fileURLWithPath: "/")
    private var paths = Paths(home: URL(fileURLWithPath: "/"))

    override func setUpWithError() throws {
        tmp = fileManager.temporaryDirectory.appendingPathComponent("gluon-legacy-" + UUID().uuidString)
        try fileManager.createDirectory(at: tmp, withIntermediateDirectories: true)
        paths = Paths(home: tmp.appendingPathComponent("home"))
    }

    override func tearDown() { try? fileManager.removeItem(at: tmp) }

    /// A fake CDN: the manifest it serves, the package files by name, and the URLs requested so far.
    private final class FakeCDN {
        var manifest = ""
        /// Served instead of `manifest` when set.
        var manifestBytes: Data?
        var packages: [String: Data] = [:]
        var requested: [String] = []
        var offline = false

        func serve(_ url: URL, to file: URL) throws {
            requested.append(url.lastPathComponent)
            if offline { throw URLError(.notConnectedToInternet) }
            let body = url.lastPathComponent == ValveClient.manifestName
                ? (manifestBytes ?? Data(manifest.utf8)) : packages[url.lastPathComponent]
            guard let body else { throw URLError(.fileDoesNotExist) }
            try body.write(to: file)
        }
    }

    /// A package zip with Valve's layout (`legacycompat/` holds Steam.dll and links to the steamclient DLLs at the
    /// zip's root), and the manifest entry that describes it.
    private func publish(_ cdn: FakeCDN, steamDLL: String, members: [String] = ["Steam.dll", "SteamService.exe", "iscriptevaluator.exe"],
                         roots: [String] = ["steamclient.dll", "steamclient64.dll"], sha2: String? = nil) throws {
        let source = tmp.appendingPathComponent("zip-" + UUID().uuidString)
        try fileManager.createDirectory(at: source.appendingPathComponent("legacycompat"),
                                        withIntermediateDirectories: true)
        for name in members {
            let member = source.appendingPathComponent("legacycompat/" + name)
            try Data((name == "Steam.dll" ? steamDLL : name).utf8).write(to: member)
            // Valve's zip stores world-writable files.
            try fileManager.setAttributes([.posixPermissions: 0o666], ofItemAtPath: member.path)
        }
        for name in roots {
            try Data(("valve " + name).utf8).write(to: source.appendingPathComponent(name))
            try fileManager.createSymbolicLink(atPath: source.appendingPathComponent("legacycompat/" + name).path,
                                               withDestinationPath: "../" + name)
        }
        let zip = tmp.appendingPathComponent("package-" + UUID().uuidString + ".zip")
        let result = Process()
        result.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        result.currentDirectoryURL = source
        result.arguments = ["-q", "-r", "-y", zip.path, "."]
        try result.run()
        result.waitUntilExit()
        let data = try Data(contentsOf: zip)
        let file = "bins_misc_ubuntu12.zip." + Hashing.sha256Hex(data).prefix(8)
        cdn.packages[file] = data
        cdn.manifest = """
            "ubuntu12"
            {
            \t"bins_misc_ubuntu12"
            \t{
            \t\t"file"\t\t"\(file)"
            \t\t"size"\t\t"\(data.count)"
            \t\t"sha2"\t\t"\(sha2 ?? Hashing.sha256Hex(data))"
            \t}
            }
            """
    }

    private func fetcher(_ cdn: FakeCDN) -> LegacyCompatFetcher {
        var fetcher = LegacyCompatFetcher(paths: paths)
        fetcher.download = { url, file in try cdn.serve(url, to: file) }
        return fetcher
    }

    private func fetched(_ name: String) -> String? {
        try? String(contentsOf: paths.legacyCompatDir.appendingPathComponent(name), encoding: .utf8)
    }

    func testFetchKeepsOnlyTheFilesGluonInstallsIncludingTheSteamclientDllsFromTheZipRoot() async throws {
        let cdn = FakeCDN()
        try publish(cdn, steamDLL: "valve v1")
        var lines: [String] = []
        let outcome = try await fetcher(cdn).run(onLine: { lines.append($0) })
        XCTAssertEqual(outcome, .fetched)
        XCTAssertEqual(fetched("Steam.dll"), "valve v1")
        XCTAssertEqual(fetched("steamclient.dll"), "valve steamclient.dll")
        XCTAssertEqual(fetched("steamclient64.dll"), "valve steamclient64.dll")
        XCTAssertEqual(fetched("SteamService.exe"), "SteamService.exe")
        XCTAssertEqual(fetched("iscriptevaluator.exe"), "iscriptevaluator.exe")
        XCTAssertEqual(try fileManager.contentsOfDirectory(atPath: paths.legacyCompatDir.path).sorted(),
                       [LegacyCompatRecord.fileName, "Steam.dll", "SteamService.exe", "iscriptevaluator.exe",
                        "steamclient.dll", "steamclient64.dll"].sorted())
        XCTAssertFalse(FileSystem.isLink(paths.legacyCompatDir.appendingPathComponent("steamclient.dll").path))
        XCTAssertTrue(lines.contains { $0.contains("Fetched") })
        let mode = try fileManager.attributesOfItem(atPath: paths.legacyCompatDir.appendingPathComponent("Steam.dll").path)
        XCTAssertEqual(mode[.posixPermissions] as? Int, 0o644)
        let record = try LegacyCompatRecord.decode(Data(contentsOf: paths.legacyCompatDir
            .appendingPathComponent(LegacyCompatRecord.fileName)))
        XCTAssertEqual(record.package, "bins_misc_ubuntu12")
    }

    func testARepeatedRunOnlyReadsTheManifest() async throws {
        let cdn = FakeCDN()
        try publish(cdn, steamDLL: "valve v1")
        _ = try await fetcher(cdn).run()
        cdn.requested = []
        var lines: [String] = []
        let outcome = try await fetcher(cdn).run(onLine: { lines.append($0) })
        XCTAssertEqual(outcome, .upToDate)
        XCTAssertEqual(cdn.requested, [ValveClient.manifestName])
        XCTAssertTrue(lines.contains { $0.contains("up to date") })
    }

    func testANewPackageReplacesTheFetchedFiles() async throws {
        let cdn = FakeCDN()
        try publish(cdn, steamDLL: "valve v1")
        _ = try await fetcher(cdn).run()
        try publish(cdn, steamDLL: "valve v2")
        let outcome = try await fetcher(cdn).run()
        XCTAssertEqual(outcome, .fetched)
        XCTAssertEqual(fetched("Steam.dll"), "valve v2")
    }

    func testAMissingFileIsFetchedAgain() async throws {
        let cdn = FakeCDN()
        try publish(cdn, steamDLL: "valve v1")
        _ = try await fetcher(cdn).run()
        try fileManager.removeItem(at: paths.legacyCompatDir.appendingPathComponent("Steam.dll"))
        let outcome = try await fetcher(cdn).run()
        XCTAssertEqual(outcome, .fetched)
        XCTAssertEqual(fetched("Steam.dll"), "valve v1")
    }

    func testAPackageThatFailsValvesChecksumIsRefusedAndKeepsWhatWasFetched() async throws {
        let cdn = FakeCDN()
        try publish(cdn, steamDLL: "valve v1")
        _ = try await fetcher(cdn).run()
        try publish(cdn, steamDLL: "tampered", sha2: String(repeating: "0", count: 64))
        do {
            _ = try await fetcher(cdn).run()
            XCTFail("a download that does not match the manifest must be refused")
        } catch let error as SetupError {
            XCTAssertTrue(error.message.contains("checksum"), error.message)
        }
        XCTAssertEqual(fetched("Steam.dll"), "valve v1")
    }

    func testAPackageWithoutTheFileIsAnError() async throws {
        let cdn = FakeCDN()
        try publish(cdn, steamDLL: "x", members: ["SteamService.exe"])
        do {
            _ = try await fetcher(cdn).run()
            XCTFail("a package without Steam.dll must fail")
        } catch let error as SetupError {
            XCTAssertTrue(error.message.contains("Steam.dll"), error.message)
        }
        XCTAssertFalse(paths.legacyCompatDir.entryExists)
    }

    func testAPackageWithoutTheInstallScriptEvaluatorIsAnError() async throws {
        let cdn = FakeCDN()
        try publish(cdn, steamDLL: "x", members: ["Steam.dll", "SteamService.exe"])
        do {
            _ = try await fetcher(cdn).run()
            XCTFail("a package without iscriptevaluator.exe must fail")
        } catch let error as SetupError {
            XCTAssertTrue(error.message.contains("iscriptevaluator.exe"), error.message)
        }
    }

    func testAPackageWithoutASteamclientDllIsAnError() async throws {
        let cdn = FakeCDN()
        try publish(cdn, steamDLL: "x", roots: ["steamclient.dll"])
        do {
            _ = try await fetcher(cdn).run()
            XCTFail("a package without steamclient64.dll must fail")
        } catch let error as SetupError {
            XCTAssertTrue(error.message.contains("steamclient64.dll"), error.message)
        }
        XCTAssertFalse(paths.legacyCompatDir.entryExists)
    }

    func testAManifestWithoutThePackageIsAnError() async throws {
        let cdn = FakeCDN()
        cdn.manifest = "\"ubuntu12\"\n{\n\"version\" \"1\"\n}\n"
        do {
            _ = try await fetcher(cdn).run()
            XCTFail("a manifest without the package must fail")
        } catch let error as SetupError {
            XCTAssertTrue(error.message.contains("bins_misc_ubuntu12"), error.message)
        }
    }

    func testAnUnreadableManifestIsAReadErrorNotAMissingPackage() async throws {
        let cdn = FakeCDN()
        cdn.manifestBytes = Data([0xFF, 0xFE, 0xFD])  // not UTF-8
        do {
            _ = try await fetcher(cdn).run()
            XCTFail("a manifest that cannot be read must fail")
        } catch is SetupError {
            XCTFail("the read error itself is expected, not a claim that the package is missing")
        } catch {}
    }

    func testBeingOfflineIsAnErrorThatLeavesTheFilesAlone() async throws {
        let cdn = FakeCDN()
        try publish(cdn, steamDLL: "valve v1")
        _ = try await fetcher(cdn).run()
        cdn.offline = true
        do {
            _ = try await fetcher(cdn).run()
            XCTFail("an offline fetch must fail")
        } catch let error as SetupError {
            XCTAssertTrue(error.message.contains("Valve"), error.message)
        }
        XCTAssertEqual(fetched("Steam.dll"), "valve v1")
    }
}
