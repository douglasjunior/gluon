import Foundation
import GluonKit

/// The latest published runtime of each variant, from the signed runtime catalog (ADR 0057). Decoding validates every
/// entry, so the installer can trust the URL, hashes and size it is given; `SignedCatalog` decodes only bytes whose
/// signature it checked.
public struct RuntimeCatalog: Equatable, Sendable {
    /// The catalog's own format; a catalog of any other format is refused.
    public static let supportedFormat = 2
    public static let fileName = "runtimes.json"
    public static let signatureFileName = fileName + ".sig"

    /// Only ever grows from one published catalog to the next, so an older catalog served again is recognized
    /// (`SignedCatalog`).
    public var sequence: Int64
    /// Every entry of a variant this build knows, whatever its runtime format.
    public var releases: [WineVariant: RuntimeRelease]

    public init(sequence: Int64, releases: [WineVariant: RuntimeRelease]) {
        self.sequence = sequence
        self.releases = releases
    }

    /// The release of `variant` this Gluon can install: listed, and of this Gluon's runtime format.
    public func release(for variant: WineVariant) -> RuntimeRelease? {
        guard let release = releases[variant], release.formatMatch() == .compatible else { return nil }
        return release
    }

    /// How the listed release of `variant` compares with this Gluon's runtime format; nil when none is listed.
    public func formatMatch(for variant: WineVariant) -> RuntimeFormatMatch? { releases[variant]?.formatMatch() }

    /// Parses and validates `runtimes.json`. Variants this build does not know are skipped, so a catalog that adds one
    /// keeps working; a known variant with a malformed entry makes the whole catalog invalid.
    public static func decode(_ data: Data) throws -> RuntimeCatalog {
        let file: File
        do {
            file = try JSONDecoder().decode(File.self, from: data)
        } catch {
            throw CatalogFailure.malformed("not valid JSON: \(error.localizedDescription)")
        }
        guard file.format == supportedFormat else {
            throw CatalogFailure.malformed("format \(file.format); this Gluon reads format \(supportedFormat)")
        }
        guard file.sequence > 0 else { throw CatalogFailure.malformed("no sequence") }
        var releases: [WineVariant: RuntimeRelease] = [:]
        for (name, entry) in file.runtimes {
            guard let variant = WineVariant(rawValue: name) else { continue }
            releases[variant] = try entry.validated(variant: name)
        }
        return RuntimeCatalog(sequence: file.sequence, releases: releases)
    }

    // MARK: File format

    private struct File: Decodable {
        let format: Int
        let sequence: Int64
        let runtimes: [String: Entry]
    }

    private struct Entry: Decodable {
        let hash: String
        let url: String
        let sha256: String
        let size: Int64
        let runtimeFormat: Int

        func validated(variant: String) throws -> RuntimeRelease {
            func invalid(_ what: String) -> CatalogFailure { .malformed("\(variant) has \(what)") }
            guard Self.isSHA256(hash) else { throw invalid("a malformed hash") }
            guard Self.isSHA256(sha256) else { throw invalid("a malformed sha256") }
            guard size > 0 else { throw invalid("no size") }
            guard runtimeFormat > 0 else { throw invalid("no runtime format") }
            guard let parsed = URL(string: url), parsed.scheme == "https", parsed.host != nil else {
                throw invalid("a URL that is not https")
            }
            return RuntimeRelease(hash: hash, url: parsed, sha256: sha256, size: size, runtimeFormat: runtimeFormat)
        }

        private static func isSHA256(_ text: String) -> Bool {
            text.count == 64 && text.allSatisfy { $0.isHexDigit && !$0.isUppercase }
        }
    }
}
