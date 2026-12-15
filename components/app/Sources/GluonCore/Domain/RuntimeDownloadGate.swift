import Foundation
import GluonKit

/// Whether a runtime can be downloaded now, and which release (ADR 0057). The one rule behind every place a download
/// starts or is offered (setup, Settings, Home, the runtime offer) and behind the installer's own refusal.
public enum RuntimeDownloadGate {
    /// The release to install, or why there is none: no verified catalog (or it does not list the variant), or a
    /// release `refusal` names.
    public static func release(of variant: WineVariant, in catalog: RuntimeCatalog?,
                               canVerifySignatures: Bool) -> Result<RuntimeRelease, RuntimeInstallFailure> {
        guard let listed = catalog?.releases[variant] else { return .failure(.catalogUnavailable) }
        if let refusal = refusal(of: listed, canVerifySignatures: canVerifySignatures) { return .failure(refusal) }
        return .success(listed)
    }

    /// Why this Gluon must not download `release`: it has another runtime format, or this copy cannot check a
    /// runtime's signature. Nil when it may.
    public static func refusal(of release: RuntimeRelease, canVerifySignatures: Bool) -> RuntimeInstallFailure? {
        switch release.formatMatch() {
        case .needsNewerGluon: return .needsNewerGluon
        case .runtimeTooOld: return .runtimeTooOld
        case .compatible: return canVerifySignatures ? nil : .developmentCopy
        }
    }
}
