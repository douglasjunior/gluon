import Foundation
import GluonKit

/// Fetches Valve's legacycompat files from Valve's client CDN into `Paths.legacyCompatDir` (ADR 0039): the package
/// Linux Steam fills its own `legacycompat` folder from, checked against the size and SHA-256 in Valve's manifest. Only
/// the files in `LegacyCompat.files` are kept. Gluon never ships them; the user's Mac downloads them.
public struct LegacyCompatFetcher {
    public enum Outcome: Equatable {
        case fetched
        case upToDate
    }

    public var paths: Paths
    /// Downloads a URL into a file; injectable so tests need no network.
    public var download: (_ url: URL, _ file: URL) async throws -> Void = Self.downloadFromValve

    public init(paths: Paths = Paths()) { self.paths = paths }

    public func run(onLine: (String) -> Void = { _ in }) async throws -> Outcome {
        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("gluon-legacycompat-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }

        let package = try await currentPackage(work: work)
        guard LegacyCompatRecord.needsFetch(installed: installedRecord(), filesPresent: filesPresent(),
                                            available: package) else {
            onLine("   Valve's compatibility files are up to date.")
            return .upToDate
        }
        onLine("   Downloading \(package.file) (\(package.size / 1_000_000) MB) from Valve.")
        let archive = work.appendingPathComponent(package.file)
        try await fetch(ValveClient.url(of: package.file), to: archive)
        try verify(archive, against: package)
        let staged = work.appendingPathComponent(LegacyCompat.appSupportFolder)
        try await extract(archive, to: staged)
        try LegacyCompatRecord(package: package).encoded()
            .write(to: staged.appendingPathComponent(LegacyCompatRecord.fileName))
        try replaceFetched(with: staged)
        let names = LegacyCompat.files.map(\.name).joined(separator: ", ")
        onLine("   Fetched \(names) into \(paths.legacyCompatDir.path).")
        return .fetched
    }

    // MARK: Valve's manifest and package

    private func currentPackage(work: URL) async throws -> ValveClientPackage {
        let file = work.appendingPathComponent(ValveClient.manifestName)
        try await fetch(ValveClient.url(of: ValveClient.manifestName), to: file)
        let text = try String(contentsOf: file, encoding: .utf8)
        guard let package = ValveClient.package(named: ValveClient.legacyCompatPackage, in: text) else {
            throw SetupError("Valve's client manifest has no \(ValveClient.legacyCompatPackage) package")
        }
        return package
    }

    private func fetch(_ url: URL, to file: URL) async throws {
        do {
            try await download(url, file)
        } catch {
            throw SetupError("could not download \(url.lastPathComponent) from Valve: \(error.localizedDescription)")
        }
    }

    private func verify(_ archive: URL, against package: ValveClientPackage) throws {
        let data = try Data(contentsOf: archive, options: .mappedIfSafe)
        guard data.count == package.size, Hashing.sha256Hex(data) == package.sha2 else {
            throw SetupError("\(package.file) does not match Valve's size and checksum; refusing it")
        }
    }

    /// Extracts only the wanted members, flat (Valve's package also holds symlinks and unrelated binaries; the
    /// `legacycompat/steamclient*.dll` entries are links to the copies at the zip's root, which are extracted instead).
    private func extract(_ archive: URL, to folder: URL) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let members = LegacyCompat.files.map(\.packageMember)
        let result = try await ProcessRunner.run(
            "/usr/bin/unzip", ["-o", "-j", "-q", "-d", folder.path, archive.path] + members, timeout: 120)
        for entry in LegacyCompat.files {
            let file = folder.appendingPathComponent(entry.name)
            guard file.isRegularFile else {
                throw SetupError("Valve's \(ValveClient.legacyCompatPackage) package has no \(entry.packageMember)"
                    + (result.ok ? "" : ": " + result.output.trimmingCharacters(in: .whitespacesAndNewlines)))
            }
            // Valve's zip stores world-writable modes.
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        }
    }

    // MARK: What is already fetched

    private func installedRecord() -> LegacyCompatRecord? {
        let file = paths.legacyCompatDir.appendingPathComponent(LegacyCompatRecord.fileName)
        return (try? Data(contentsOf: file)).flatMap { try? LegacyCompatRecord.decode($0) }
    }

    private func filesPresent() -> Bool {
        LegacyCompat.files.allSatisfy { paths.legacyCompatDir.appendingPathComponent($0.name).isRegularFile }
    }

    private func replaceFetched(with staged: URL) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: paths.appSupport, withIntermediateDirectories: true)
        // Not atomic: a crash between the two calls leaves no folder, which the next setup sees as "not fetched" and
        // fetches again; the launcher places nothing from a missing folder.
        if paths.legacyCompatDir.entryExists { try fileManager.removeItem(at: paths.legacyCompatDir) }
        try fileManager.moveItem(at: staged, to: paths.legacyCompatDir)
    }

    // MARK: Network

    /// The real download: Valve's CDN answers 200 with the file.
    public static func downloadFromValve(_ url: URL, to file: URL) async throws {
        let (temporary, response) = try await URLSession.shared.download(from: url)
        defer { try? FileManager.default.removeItem(at: temporary) }
        if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 {
            throw URLError(.badServerResponse, userInfo: [NSLocalizedDescriptionKey: "HTTP \(status)"])
        }
        try? FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: temporary, to: file)
    }
}
