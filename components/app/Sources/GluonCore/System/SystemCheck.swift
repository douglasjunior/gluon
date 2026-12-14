import Foundation

/// The "Check your Mac" probes. Each returns a `CheckItem` ready for the UI.
public struct SystemCheck {
    private static let bytesPerGB: Int64 = 1_000_000_000

    public var paths: Paths
    public var applicationDirs: [String]
    public var useSpotlight: Bool
    /// Free space setup needs: the chosen runtime's download and unpacked size, or this floor when it is unknown.
    public var requiredBytes: Int64 = 2 * SystemCheck.bytesPerGB
    /// Rosetta runs the `cx` runtime; a Mac that only uses `arm64` does not need it.
    public var rosettaRequired = true

    public init(paths: Paths = Paths(), applicationDirs: [String] = ["/Applications"], useSpotlight: Bool = true) {
        self.paths = paths
        self.applicationDirs = applicationDirs
        self.useSpotlight = useSpotlight
    }

    public static func isAppleSilicon() -> Bool {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0 && value == 1
    }

    public static func macOSVersion() -> OperatingSystemVersion { ProcessInfo.processInfo.operatingSystemVersion }

    public func chip() -> CheckItem {
        let ok = Self.isAppleSilicon()
        let detail = ok
            ? L("This Mac has an Apple chip.")
            : L("This Mac has an Intel chip. Gluon only works on Macs with an Apple chip (M1 or newer).")
        return CheckItem(id: .chip, status: ok ? .ok : .failed, detail: detail)
    }

    /// Always passes: the app is built for Gluon's minimum macOS (`LSMinimumSystemVersion`), so macOS does not open it
    /// on an older one. The row shows which version this Mac runs.
    public func macOS(_ version: OperatingSystemVersion = SystemCheck.macOSVersion()) -> CheckItem {
        CheckItem(id: .macos, status: .ok, detail: L("macOS %@", "\(version.majorVersion).\(version.minorVersion)"))
    }

    public func rosetta() async -> CheckItem {
        let ok = await Rosetta.isInstalled()
        let missing = rosettaRequired
            ? L("Not installed yet. Gluon needs it to run Windows games.")
            : L("Not installed, and not needed: ARM native (FEX) runs without it.")
        return CheckItem(id: .rosetta, status: ok ? .ok : .needsAction, detail: ok ? L("Installed.") : missing,
                         required: rosettaRequired)
    }

    public func space(at url: URL? = nil) -> CheckItem {
        let volume = url ?? paths.home
        let free = (try? volume.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage ?? 0
        let freeGB = free / Self.bytesPerGB
        let neededGB = requiredBytes / Self.bytesPerGB + (requiredBytes % Self.bytesPerGB == 0 ? 0 : 1)
        if free >= requiredBytes {
            return CheckItem(id: .space, status: .ok,
                             detail: L("%lld GB free (about %lld GB needed).", freeGB, neededGB))
        }
        let low = L("Only %lld GB free. Gluon needs about %lld GB. Free up some space, then check again.",
                    freeGB, neededGB)
        return CheckItem(id: .space, status: .failed, detail: low)
    }

    /// The synchronous probes; Rosetta and Steam are checked asynchronously afterwards.
    public func quick() -> [CheckItem] { [chip(), macOS(), space()] }
}
