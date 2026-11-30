import Foundation

public enum AppLocation {
    /// True when the bundle runs from a disk image or an App Translocation sandbox (path not stable).
    public static func isUnstable(path: String) -> Bool {
        path.hasPrefix("/Volumes/") || path.contains("/AppTranslocation/")
    }
    public static func isUnstable(bundle: Bundle = .main) -> Bool { isUnstable(path: bundle.bundlePath) }

    /// Copies the running app to /Applications (or `destination`) and relaunches the copy.
    public static func moveToApplications(bundle: Bundle = .main, destination: String = "/Applications") async -> Bool {
        let dst = destination + "/Gluon.app"
        try? FileManager.default.removeItem(atPath: dst)
        guard let r = try? await ProcessRunner.run("/usr/bin/ditto", [bundle.bundlePath, dst], timeout: 300), r.ok else { return false }
        _ = try? await ProcessRunner.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", dst], timeout: 30)
        _ = try? await ProcessRunner.run("/usr/bin/open", ["-n", dst], timeout: 10)
        return true
    }
}
