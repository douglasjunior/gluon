import Foundation

/// The "Check your Mac" probes. Each returns a `CheckItem` ready for the UI.
public struct SystemCheck {
    private static let minimumMacOSMajorVersion = 13
    private static let bytesPerGB: Int64 = 1_000_000_000

    public var paths: Paths
    public var applicationDirs: [String]
    public var useSpotlight: Bool
    public var requiredBytes: Int64 = 2 * SystemCheck.bytesPerGB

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

    public func macOS(_ version: OperatingSystemVersion = SystemCheck.macOSVersion()) -> CheckItem {
        let label = "\(version.majorVersion).\(version.minorVersion)"
        if version.majorVersion < Self.minimumMacOSMajorVersion {
            let msg = L("macOS %@ is too old. Update to macOS 13 or newer in System Settings, then check again.",
                        label)
            return CheckItem(id: .macos, status: .failed, detail: msg)
        }
        return CheckItem(id: .macos, status: .ok, detail: L("macOS %@", label))
    }

    public func rosetta() async -> CheckItem {
        let ok = await Rosetta.isInstalled()
        let detail = ok ? L("Installed.") : L("Not installed yet. Gluon needs it to run Windows games.")
        return CheckItem(id: .rosetta, status: ok ? .ok : .needsAction, detail: detail)
    }

    public func steam() async -> (CheckItem, [SteamInstall]) {
        let all = await SteamLocator.locate(home: paths.home, applicationDirs: applicationDirs,
                                            useSpotlight: useSpotlight)
        if let found = SteamLocator.found(all).first {
            return (CheckItem(id: .steam, status: .ok, detail: L("Found at %@", found.path)), all)
        }
        let detail = L("Steam is not installed. Download it, install it, then press Check again.")
        return (CheckItem(id: .steam, status: .needsAction, detail: detail), all)
    }

    public func space(at url: URL? = nil) -> CheckItem {
        let volume = url ?? paths.home
        let free = (try? volume.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage ?? 0
        let freeGB = free / Self.bytesPerGB
        let neededGB = requiredBytes / Self.bytesPerGB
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
