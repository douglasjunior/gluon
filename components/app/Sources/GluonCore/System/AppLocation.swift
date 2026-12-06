import Foundation

public enum AppLocation {
    private static let appName = "Gluon.app"
    private static let ditto = "/usr/bin/ditto"
    private static let xattr = "/usr/bin/xattr"
    private static let open = "/usr/bin/open"
    private static let quarantineAttribute = "com.apple.quarantine"

    /// True when the bundle runs from a disk image or an App Translocation sandbox (path not stable).
    public static func isUnstable(path: String) -> Bool {
        path.hasPrefix("/Volumes/") || path.contains("/AppTranslocation/")
    }

    public static func isUnstable(bundle: Bundle = .main) -> Bool { isUnstable(path: bundle.bundlePath) }

    /// Copies the running app to /Applications (or `destination`) and relaunches the copy.
    public static func moveToApplications(bundle: Bundle = .main, destination: String = "/Applications") async -> Bool {
        let target = destination + "/" + appName
        try? FileManager.default.removeItem(atPath: target)
        guard let copy = try? await ProcessRunner.run(ditto, [bundle.bundlePath, target], timeout: 300),
              copy.ok else { return false }
        _ = try? await ProcessRunner.run(xattr, ["-dr", quarantineAttribute, target], timeout: 30)
        _ = try? await ProcessRunner.run(open, ["-n", target], timeout: 10)
        return true
    }
}
