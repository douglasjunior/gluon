import Foundation

public enum CheckStatus: Equatable { case waiting, checking, ok, needsAction, failed }

public struct CheckItem: Identifiable, Equatable {
    public enum ID: String { case chip, macos, rosetta, steam, space }
    public var id: ID
    public var status: CheckStatus
    public var detail: String
    public var required = true
    public init(id: ID, status: CheckStatus, detail: String, required: Bool = true) {
        self.id = id; self.status = status; self.detail = detail; self.required = required
    }
}

public struct SystemCheck {
    public var paths: Paths
    public var applicationDirs: [String]
    public var useSpotlight: Bool
    public var requiredBytes: Int64 = 2 * 1_000_000_000
    public init(paths: Paths = Paths(), applicationDirs: [String] = ["/Applications"], useSpotlight: Bool = true) {
        self.paths = paths; self.applicationDirs = applicationDirs; self.useSpotlight = useSpotlight
    }

    public static func isAppleSilicon() -> Bool {
        var v: Int32 = 0; var n = MemoryLayout<Int32>.size
        return sysctlbyname("hw.optional.arm64", &v, &n, nil, 0) == 0 && v == 1
    }
    public static func macOSVersion() -> OperatingSystemVersion { ProcessInfo.processInfo.operatingSystemVersion }

    public func chip() -> CheckItem {
        let ok = Self.isAppleSilicon()
        return CheckItem(id: .chip, status: ok ? .ok : .failed,
                         detail: ok ? L("This Mac has an Apple chip.") : L("This Mac has an Intel chip. Gluon only works on Macs with an Apple chip (M1 or newer)."))
    }
    public func macOS(_ v: OperatingSystemVersion = SystemCheck.macOSVersion()) -> CheckItem {
        let s = "\(v.majorVersion).\(v.minorVersion)"
        if v.majorVersion < 13 { return CheckItem(id: .macos, status: .failed, detail: L("macOS %@ is too old. Update to macOS 13 or newer in System Settings, then check again.", s)) }
        return CheckItem(id: .macos, status: .ok, detail: L("macOS %@", s))
    }
    public func rosetta() async -> CheckItem {
        let ok = await Rosetta.isInstalled()
        return CheckItem(id: .rosetta, status: ok ? .ok : .needsAction,
                         detail: ok ? L("Installed.") : L("Not installed yet. Gluon needs it to run Windows games."))
    }
    public func steam() async -> (CheckItem, [SteamInstall]) {
        let all = await SteamLocator.locate(home: paths.home, applicationDirs: applicationDirs, useSpotlight: useSpotlight)
        if let f = SteamLocator.found(all).first {
            return (CheckItem(id: .steam, status: .ok, detail: L("Found at %@", f.path)), all)
        }
        return (CheckItem(id: .steam, status: .needsAction, detail: L("Steam is not installed. Download it, install it, then press Check again.")), all)
    }
    public func space(at url: URL? = nil) -> CheckItem {
        let u = url ?? paths.home
        let free = (try? u.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage ?? 0
        let gb = free / 1_000_000_000
        let need = requiredBytes / 1_000_000_000
        if free >= requiredBytes { return CheckItem(id: .space, status: .ok, detail: L("%lld GB free (about %lld GB needed).", gb, need)) }
        return CheckItem(id: .space, status: .failed, detail: L("Only %lld GB free. Gluon needs about %lld GB. Free up some space, then check again.", gb, need))
    }
    public func quick() -> [CheckItem] { [chip(), macOS(), space()] }
}
