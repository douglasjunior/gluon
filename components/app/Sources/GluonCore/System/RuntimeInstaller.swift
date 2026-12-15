import Foundation
import GluonKit

/// Installs a runtime listed in the catalog (ADR 0057): refuses one of another runtime format or one it cannot check the
/// signature of, checks the free space, downloads its archive, checks it against the catalog's size and SHA-256, unpacks
/// it next to `runtimes/<variant>`, checks that it is the runtime the catalog named and that Gluon's team signed it and
/// Apple notarized it (`RuntimeSignatureVerifier`), and swaps it into place. The installed runtime stays locked (`RuntimeLock`) from the start, so no game starts
/// on it meanwhile, and the install refuses to start while a game runs on it. A failure or cancellation at any point
/// leaves the installed runtime as it was. Every failure is a `RuntimeInstallFailure`.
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
    /// The bytes free for an install on the volume of a folder; injectable so tests need no full disk.
    public var freeSpace: @Sendable (_ folder: URL) -> Int64? = { folder in
        (try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage
    }

    /// The macOS this Mac runs; an unsupported runtime is not installed (`WineVariant.minimumMacOS`).
    public var macOS = SystemCheck.macOSVersion()
    /// Checks the unpacked runtime's signature; its team id comes from this app's Info.plist.
    public var signature = RuntimeSignatureVerifier(teamID: RuntimeSignatureVerifier.appTeamID())

    public init(paths: Paths = Paths()) { store = RuntimeStore(paths: paths) }

    private var paths: Paths { store.paths }

    public func install(_ variant: WineVariant, release: RuntimeRelease,
                        onPhase: @escaping @Sendable (RuntimeInstallPhase) -> Void = { _ in }) async throws {
        do { try requireSupported(variant) } catch { throw RuntimeInstallFailure.other("\(error)") }
        try requireInstallable(release)
        let lock = try store.lockInstalled(variant)
        defer { withExtendedLifetime(lock) {} }
        let fileManager = FileManager.default
        let work = paths.newRuntimeWorkDir(variant)
        do {
            for stale in paths.runtimeWorkDirs(variant) { try fileManager.removeItem(at: stale) }
            try fileManager.createDirectory(at: work, withIntermediateDirectories: true)
        } catch { throw RuntimeInstallFailure.other(SetupError(wrapping: error).message) }
        defer { try? fileManager.removeItem(at: work) }
        try requireSpace(for: release, in: work)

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
        } catch {
            throw RuntimeInstallFailure.unpackFailed((error as? SetupError)?.message ?? error.localizedDescription)
        }
        try Task.checkCancellation()
        let staged = unpacked.appendingPathComponent(Self.archiveRoot)
        guard let marker = RuntimeStore.marker(at: staged), marker.variant == variant,
              marker.hash == release.hash else {
            throw RuntimeInstallFailure.unpackFailed("the archive does not hold the \(variant.rawValue) runtime "
                + release.hash)
        }
        onPhase(.checkingSignature)
        try await signature.verify(runtime: staged)
        try Task.checkCancellation()
        do {
            try DirectoryReplacement.replace(paths.runtimeDir(variant), with: staged)
        } catch { throw RuntimeInstallFailure.other("\(error)") }
    }

    /// Throws for a release this Gluon must not download (`RuntimeDownloadGate`), before anything is fetched.
    private func requireInstallable(_ release: RuntimeRelease) throws {
        if let refusal = RuntimeDownloadGate.refusal(of: release, canVerifySignatures: signature.teamID != nil) {
            throw refusal
        }
    }

    /// Throws `noSpace` when the volume cannot hold what the install needs (`RuntimeRelease.requiredDiskBytes`). A
    /// volume that does not say is given the benefit of the doubt: the download then fails on its own.
    private func requireSpace(for release: RuntimeRelease, in folder: URL) throws {
        guard let available = freeSpace(folder), available < release.requiredDiskBytes else { return }
        throw RuntimeInstallFailure.noSpace(needed: release.requiredDiskBytes, available: available)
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
            throw RuntimeInstallFailure.network(error.localizedDescription)
        }
    }

    private func verify(_ archive: URL, against release: RuntimeRelease, variant: WineVariant) throws {
        let size = (try? FileManager.default.attributesOfItem(atPath: archive.path)[.size] as? Int64) ?? -1
        guard size == release.size,
              let data = try? Data(contentsOf: archive, options: .alwaysMapped),
              Hashing.sha256Hex(data) == release.sha256 else { throw RuntimeInstallFailure.checksumMismatch }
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
