import Foundation

extension RuntimeCatalog {
    /// The catalog shipped in Gluon.app (`Paths.runtimeCatalogFile`); nil when there is none, and an error when it
    /// cannot be used.
    public static func bundled(bundle: Bundle = .main,
                               env: [String: String] = ProcessInfo.processInfo.environment) throws -> RuntimeCatalog? {
        guard let file = Paths.runtimeCatalogFile(bundle: bundle, env: env) else { return nil }
        let data: Data
        do { data = try Data(contentsOf: file) } catch { throw SetupError(wrapping: error) }
        return try decode(data)
    }
}
