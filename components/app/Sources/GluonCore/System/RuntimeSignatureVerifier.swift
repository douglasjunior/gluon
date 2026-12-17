import Foundation

/// Checks that a downloaded runtime is the one Gluon's CI signed and Apple notarized, after it is unpacked and before
/// it replaces the installed one (ADR 0057). The archive's SHA-256 only ties it to the catalog; this ties the code to
/// Gluon's Apple team. The checked code is what runs a game: the Wine loaders (`bin/wine`, `lib/wine/*-unix/wine`)
/// and any `wine.app` bundle next to them. Each must satisfy `codesign --verify --strict` against
/// `requirement(teamID:)`, which includes Apple's notarization; a bundle must also pass Gatekeeper's
/// `spctl --assess --type execute`, which assesses apps only and refuses a bare executable as "not an app".
public struct RuntimeSignatureVerifier: Sendable {
    /// Runs a system tool with arguments and returns its result; injectable so tests need no signed runtime.
    public typealias Runner = @Sendable (_ tool: String, _ arguments: [String]) async throws -> ProcessResult

    /// The Info.plist key build-app.sh writes the Apple team id into (components/app/Resources/Info.plist).
    public static let teamIDInfoKey = "GluonRuntimeTeamIdentifier"
    static let codesign = "/usr/bin/codesign"
    static let spctl = "/usr/sbin/spctl"
    /// Only the system tools, whatever the user's PATH holds.
    private static let toolEnvironment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
    /// The notarization check may ask Apple's servers about each file.
    private static let toolTimeout: TimeInterval = 120

    /// The Apple team that signs the published runtimes; nil in a development copy signed ad hoc, which then
    /// installs no downloaded runtime (`RuntimeInstallFailure.developmentCopy`).
    public var teamID: String?
    public var run: Runner = { tool, arguments in
        try await ProcessRunner.run(tool, arguments, env: toolEnvironment, timeout: toolTimeout)
    }

    public init(teamID: String?) { self.teamID = teamID }

    /// The team id the app was built with: the Info.plist value, when it is a 10-character Apple team id.
    public static func appTeamID(bundle: Bundle = .main) -> String? {
        guard let value = bundle.object(forInfoDictionaryKey: teamIDInfoKey) as? String,
              value.count == 10, value.allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) }) else {
            return nil
        }
        return value
    }

    /// Code signed with a Developer ID certificate of `teamID`, and notarized.
    public static func requirement(teamID: String) -> String {
        "anchor apple generic and certificate leaf[subject.OU] = \"\(teamID)\" and notarized"
    }

    static func codesignArguments(_ file: URL, teamID: String) -> [String] {
        ["--verify", "--strict", "--check-notarization", "-R", "=" + requirement(teamID: teamID), file.path]
    }

    static func spctlArguments(_ bundle: URL) -> [String] { ["--assess", "--type", "execute", bundle.path] }

    /// Throws `RuntimeInstallFailure.developmentCopy` without a team id, and `untrusted` naming the first file that
    /// fails or the missing loader.
    public func verify(runtime: URL) async throws {
        guard let teamID else { throw RuntimeInstallFailure.developmentCopy }
        let loader = runtime.appendingPathComponent("bin/wine")
        guard loader.isRegularFile else { throw RuntimeInstallFailure.untrusted("bin/wine is missing") }
        for file in [loader] + Self.unixLoaders(in: runtime) {
            try await check(Self.codesign, Self.codesignArguments(file, teamID: teamID), file, in: runtime)
            if file.pathExtension == "app" {
                try await check(Self.spctl, Self.spctlArguments(file), file, in: runtime)
            }
        }
    }

    /// `lib/wine/*-unix/wine` and `lib/wine/*-unix/wine.app` that exist, in a stable order.
    static func unixLoaders(in runtime: URL) -> [URL] {
        let lib = runtime.appendingPathComponent("lib/wine")
        let folders = ((try? FileManager.default.contentsOfDirectory(atPath: lib.path)) ?? [])
            .filter { $0.hasSuffix("-unix") }.sorted()
        return folders.flatMap { folder in
            ["wine", "wine.app"].map { lib.appendingPathComponent(folder).appendingPathComponent($0) }
                .filter(\.entryExists)
        }
    }

    private func check(_ tool: String, _ arguments: [String], _ file: URL, in runtime: URL) async throws {
        let name = String(file.path.dropFirst(runtime.path.count + 1))
        let result: ProcessResult
        do {
            result = try await run(tool, arguments)
        } catch {
            throw RuntimeInstallFailure.untrusted("\(name): \(URL(fileURLWithPath: tool).lastPathComponent) "
                + "did not run: \(error)")
        }
        guard result.ok else {
            let output = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
            throw RuntimeInstallFailure.untrusted("\(name): " + (result.timedOut ? "the check timed out" : output))
        }
    }
}
