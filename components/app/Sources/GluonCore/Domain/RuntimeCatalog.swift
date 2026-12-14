import Foundation
import GluonKit

/// The runtimes this Gluon.app can install, read from its `runtimes.json` (ADR 0057). Decoding validates every entry,
/// so the installer can trust the URL, hashes and size it is given.
public struct RuntimeCatalog: Equatable, Sendable {
    public static let supportedFormat = 1
    public static let fileName = "runtimes.json"

    public var releases: [WineVariant: RuntimeRelease]

    public init(releases: [WineVariant: RuntimeRelease]) { self.releases = releases }

    public func release(for variant: WineVariant) -> RuntimeRelease? { releases[variant] }

    /// Parses and validates `runtimes.json`. Variants this build does not know are skipped, so a newer catalog keeps
    /// working; a known variant with a malformed entry makes the whole catalog invalid.
    public static func decode(_ data: Data) throws -> RuntimeCatalog {
        let file: File
        do {
            file = try JSONDecoder().decode(File.self, from: data)
        } catch {
            throw SetupError("\(fileName) is not valid JSON: \(error.localizedDescription)")
        }
        guard file.format == supportedFormat else {
            throw SetupError("\(fileName) has format \(file.format); this Gluon reads format \(supportedFormat)")
        }
        var releases: [WineVariant: RuntimeRelease] = [:]
        for (name, entry) in file.runtimes {
            guard let variant = WineVariant(rawValue: name) else { continue }
            releases[variant] = try entry.validated(variant: name)
        }
        return RuntimeCatalog(releases: releases)
    }

    // MARK: File format

    private struct File: Decodable {
        let format: Int
        let runtimes: [String: Entry]
    }

    private struct Entry: Decodable {
        let hash: String
        let url: String
        let sha256: String
        let size: Int64

        func validated(variant: String) throws -> RuntimeRelease {
            func invalid(_ what: String) -> SetupError { SetupError("\(fileName): \(variant) has \(what)") }
            guard Self.isSHA256(hash) else { throw invalid("a malformed hash") }
            guard Self.isSHA256(sha256) else { throw invalid("a malformed sha256") }
            guard size > 0 else { throw invalid("no size") }
            guard let parsed = URL(string: url), parsed.scheme == "https", parsed.host != nil else {
                throw invalid("a URL that is not https")
            }
            return RuntimeRelease(hash: hash, url: parsed, sha256: sha256, size: size)
        }

        private static func isSHA256(_ text: String) -> Bool {
            text.count == 64 && text.allSatisfy { $0.isHexDigit && !$0.isUppercase }
        }
    }
}
