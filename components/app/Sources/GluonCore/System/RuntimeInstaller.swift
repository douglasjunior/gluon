import Foundation
import GluonKit

/// Installs a runtime listed in the catalog (ADR 0057): downloads its archive, checks it against the catalog's size
/// and SHA-256, unpacks it next to `runtimes/<variant>`, checks that it is the runtime the catalog named, and swaps it
/// into place. A failure or cancellation at any point leaves the installed runtime as it was.
public struct RuntimeInstaller: Sendable {
    /// The archive's single top-level folder.
    private static let archiveRoot = "runtime"
    /// The published archive format (`.tar.xz`, see scripts/runtime-artifact.sh).
    public static let archiveExtension = "tar.xz"
    private static let archiveName = "runtime." + archiveExtension
    /// Unpacking sees only the system tools: macOS's bsdtar reads xz with its built-in liblzma, and a Homebrew tool on
    /// the user's PATH must neither be needed nor change the result.
    private static let untarEnvironment = ["PATH": "/usr/bin:/bin"]
    private static let untarTimeout: TimeInterval = 1800

    public var store: RuntimeStore
    /// Downloads a URL into a file, reporting the bytes received; injectable so tests need no network.
    public var download: @Sendable (_ url: URL, _ file: URL, _ progress: @escaping FileDownloader.Progress)
        async throws -> Void = { url, file, progress in
            try await FileDownloader.download(url, to: file, progress: progress)
        }
    /// Unpacks an archive into an existing folder; injectable so tests need no real archive.
    public var unpack: @Sendable (_ archive: URL, _ folder: URL) async throws -> Void = {
        try await RuntimeInstaller.untar($0, into: $1)
    }

    /// The macOS this Mac runs; an unsupported runtime is not installed (`WineVariant.minimumMacOS`).
    public var macOS = SystemCheck.macOSVersion()

    public init(paths: Paths = Paths()) { store = RuntimeStore(paths: paths) }

    private var paths: Paths { store.paths }

    public func install(_ variant: WineVariant, release: RuntimeRelease,
                        onPhase: @escaping @Sendable (RuntimeInstallPhase) -> Void = { _ in }) async throws {
        try requireSupported(variant)
        let fileManager = FileManager.default
        // Inside runtimes/, so the final swap is a rename on one volume; the dot keeps it apart from the variants.
        let work = paths.runtimesDir.appendingPathComponent(".install-\(variant.rawValue)-\(UUID().uuidString)")
        do {
            try fileManager.createDirectory(at: work, withIntermediateDirectories: true)
        } catch { throw SetupError(wrapping: error) }
        defer { try? fileManager.removeItem(at: work) }

        let archive = work.appendingPathComponent(Self.archiveName)
        try await fetch(variant, release, to: archive, onPhase: onPhase)
        try Task.checkCancellation()
        onPhase(.verifying)
        try verify(archive, against: release, variant: variant)
        onPhase(.unpacking)
        let unpacked = work.appendingPathComponent("unpacked")
        do {
            try fileManager.createDirectory(at: unpacked, withIntermediateDirectories: true)
            try await unpack(archive, unpacked)
            try fileManager.removeItem(at: archive)
        } catch { throw SetupError(wrapping: error) }
        try Task.checkCancellation()
        let staged = unpacked.appendingPathComponent(Self.archiveRoot)
        guard let marker = RuntimeStore.marker(at: staged), marker.variant == variant,
              marker.hash == release.hash else {
            throw SetupError("the downloaded archive does not hold the \(variant.rawValue) runtime \(release.hash)")
        }
        try DirectoryReplacement.replace(paths.runtimeDir(variant), with: staged)
    }

    /// Throws for a runtime this Mac's macOS cannot run, so neither the app nor `gluon-setup` fetches or defaults to it.
    public func requireSupported(_ variant: WineVariant) throws {
        guard variant.isSupported(on: macOS) else {
            throw SetupError("the \(variant.rawValue) runtime needs macOS \(variant.minimumMacOS.shortText) or later, "
                + "and this Mac has macOS \(macOS.shortText)")
        }
    }

    private func fetch(_ variant: WineVariant, _ release: RuntimeRelease, to archive: URL,
                       onPhase: @escaping @Sendable (RuntimeInstallPhase) -> Void) async throws {
        let throttle = ProgressThrottle(total: release.size, report: onPhase)
        throttle.report(0)
        do {
            try await download(release.url, archive) { throttle.report($0) }
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw SetupError("could not download the \(variant.rawValue) runtime: \(error.localizedDescription)")
        }
    }

    private func verify(_ archive: URL, against release: RuntimeRelease, variant: WineVariant) throws {
        let size = (try? FileManager.default.attributesOfItem(atPath: archive.path)[.size] as? Int64) ?? -1
        guard size == release.size,
              let data = try? Data(contentsOf: archive, options: .alwaysMapped),
              Hashing.sha256Hex(data) == release.sha256 else {
            throw SetupError("the downloaded \(variant.rawValue) runtime does not match its size and checksum; "
                + "refusing it")
        }
    }

    /// Unpacks with the system tar, which detects the compression by itself.
    public static func untar(_ archive: URL, into folder: URL) async throws {
        let result = try await ProcessRunner.run("/usr/bin/tar", ["-xf", archive.path, "-C", folder.path],
                                                 env: untarEnvironment, timeout: untarTimeout)
        guard result.ok else {
            throw SetupError("could not unpack \(archive.lastPathComponent): "
                + result.output.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}

/// Passes download progress on only when the whole percentage changes, so a multi-gigabyte download does not flood
/// the UI with an update per network packet.
private final class ProgressThrottle: @unchecked Sendable {
    private let lock = NSLock()
    private let total: Int64
    private let forward: @Sendable (RuntimeInstallPhase) -> Void
    private var lastPercent: Int64 = -1

    init(total: Int64, report: @escaping @Sendable (RuntimeInstallPhase) -> Void) {
        self.total = total
        forward = report
    }

    func report(_ received: Int64) {
        let percent = total > 0 ? received * 100 / total : 0
        lock.lock()
        let changed = percent != lastPercent
        lastPercent = percent
        lock.unlock()
        if changed { forward(.downloading(received: received, total: total)) }
    }
}
