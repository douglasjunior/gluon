import Foundation

/// Every external URL the app opens.
enum AppLinks {
    static let repository = URL(string: "https://github.com/douglasjunior/gluon")!
    static let releases = URL(string: "https://github.com/douglasjunior/gluon/releases")!
    static let newIssue = URL(string: "https://github.com/douglasjunior/gluon/issues/new")!
    static let license = URL(string: "https://github.com/douglasjunior/gluon/blob/main/LICENSE")!
    static let author = URL(string: "https://douglasjunior.work")!
    static let steamDownload = URL(string: "https://store.steampowered.com/about/")!
    /// System Settings > Privacy & Security > App Management.
    static let appManagementSettings =
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles")!
}
