import Foundation
import GluonCore
import GluonKit

#if DEBUG
/// Scenes of the runtime choice: the setup step, the per-game option, downloads and Settings.
extension SnapshotScenes {
    static func prepareRuntimes(_ model: AppModel) {
        model.catalog = catalog()
        model.runtimeSigningTeam = "ABCDE12345"
        model.runtimeStatus = [.cx: .current, .arm64: .notInstalled]
        model.runtimeSizes = [.cx: 4_200_000_000]
        model.settings.defaultVariant = .cx
    }

    /// A catalog listing both runtimes, of this Gluon's runtime format unless `format` names another.
    private static func catalog(format: Int = RuntimeMarker.format) -> RuntimeCatalog {
        func release(_ variant: WineVariant, _ size: Int64) -> RuntimeRelease {
            RuntimeRelease(hash: String(repeating: "a", count: 64),
                           url: URL(string: "https://example.invalid/gluon-runtime-\(variant.rawValue).tar.xz")!,
                           sha256: String(repeating: "b", count: 64), size: size, runtimeFormat: format)
        }
        return RuntimeCatalog(sequence: 1, releases: [.cx: release(.cx, 1_400_000_000),
                                                      .arm64: release(.arm64, 1_100_000_000)])
    }

    /// No catalog could be fetched, and none was cached.
    private static func catalogUnavailable(_ model: AppModel) {
        model.catalog = nil
        model.catalogFailure = .unreachable("The Internet connection appears to be offline.")
    }

    private static func downloading(_ model: AppModel, _ variant: WineVariant) {
        _ = model.runtimeDownloads.claim(variant)
        model.runtimeDownloads.advance(variant, to: .downloading(received: 450_000_000, total: 1_100_000_000))
    }

    static let runtimeScenes: [SnapshotScene] = [
        ("00-variant", { $0.runtimeStatus = [:]; $0.setupVariant = nil; $0.route = .variant }),
        ("00c-variant-old-macos", {
            $0.macOS = OperatingSystemVersion(majorVersion: 15, minorVersion: 5, patchVersion: 0)
            $0.runtimeStatus = [:]; $0.setupVariant = nil; $0.route = .variant
        }),
        ("00d-variant-catalog-unavailable", {
            catalogUnavailable($0)
            $0.runtimeStatus = [:]; $0.setupVariant = .cx; $0.route = .variant
        }),
        ("00e-variant-needs-newer-gluon", {
            $0.catalog = catalog(format: RuntimeMarker.format + 1)
            $0.runtimeStatus = [:]; $0.setupVariant = .arm64; $0.route = .variant
        }),
        ("00b-variant-arm64", { $0.runtimeStatus = [:]; $0.setupVariant = .arm64; $0.route = .variant }),
        ("02e-check-arm64-no-rosetta", {
            $0.setupVariant = .arm64
            $0.checks = [CheckItem(id: .chip, status: .ok, detail: L("This Mac has an Apple chip.")),
                         CheckItem(id: .macos, status: .ok, detail: L("macOS %@", "27.2")),
                         CheckItem(id: .rosetta, status: .needsAction,
                                   detail: L("Not installed, and not needed: ARM native (FEX) runs without it."),
                                   required: false),
                         CheckItem(id: .steam, status: .ok, detail: L("Found at %@", "/Applications/Steam.app")),
                         CheckItem(id: .space, status: .ok, detail: L("%lld GB free (about %lld GB needed).", 182, 5))]
            $0.route = .check
        }),
        ("08f-progress-downloading", {
            $0.progress.title = L("Setting up Gluon")
            $0.previewMode = .install
            $0.progress.rows = SetupJobPlan.steps(for: .install, setDefault: false, variant: .arm64)
                .map { TaskRow(id: $0.id, title: $0.title, detail: $0.detail) }
            $0.progress.rows.begin(JobStepID.runtime,
                                   RuntimeInstallPhase.downloading(received: 450_000_000, total: 1_100_000_000).detail)
            $0.route = .progress
        }),
        ("09h-home-variant-downloading", {
            withGames($0)
            var state = GameState()
            state.variant = .arm64
            $0.gameStates = ["2": state]
            downloading($0, .arm64)
            $0.route = .home
        }),
        ("09i-home-pending-runtime", {
            withGames($0)
            var state = GameState()
            state.pendingRuntime = RuntimeRequest(variant: .arm64, reason: .variantChosen)
            $0.gameStates = ["1": state]
            $0.route = .home
        }),
        ("09j-home-variant-no-d3d12", {
            withGames($0)
            // Game 1 keeps the ARM runtime the user chose before the launcher found it needs DirectX 12; game 2 follows
            // the default, which is ARM, and shows what the launcher would use instead.
            var chosen = GameState()
            chosen.variant = .arm64
            chosen.requirement = .direct3D12
            var followsDefault = GameState()
            followsDefault.requirement = .direct3D12
            $0.gameStates = ["1": chosen, "2": followsDefault]
            $0.settings.defaultVariant = .arm64
            $0.route = .home
        }),
        ("11c-settings-runtimes", {
            withGames($0)
            $0.runtimeStatus = [.cx: .outdated, .arm64: .notInstalled]
            downloading($0, .arm64)
            $0.route = .home
            $0.presented = .settings
        }),
        ("11e-settings-runtime-in-use", {
            withGames($0)
            $0.runtimeStatus = [.cx: .outdated, .arm64: .current]
            $0.runtimeDownloads.refuse(.cx, .inUse(.cx))
            $0.runtimeDownloads.refuse(.arm64, .noSpace(needed: 4_400_000_000, available: 2_100_000_000))
            $0.route = .home
            $0.presented = .settings
        }),
        ("11f-settings-runtime-needs-newer-gluon", {
            withGames($0)
            $0.catalog = catalog(format: RuntimeMarker.format + 1)
            $0.route = .home
            $0.presented = .settings
        }),
        ("11g-settings-catalog-unavailable", {
            withGames($0)
            catalogUnavailable($0)
            $0.route = .home
            $0.presented = .settings
        }),
        ("11h-settings-development-copy", {
            withGames($0)
            $0.runtimeSigningTeam = nil
            $0.runtimeStatus = [.cx: .outdated, .arm64: .notInstalled]
            $0.route = .home
            $0.presented = .settings
        }),
        ("11i-settings-untrusted-download", {
            withGames($0)
            $0.runtimeDownloads.refuse(.arm64, .untrusted("bin/wine: code failed to satisfy its requirement"))
            $0.route = .home
            $0.presented = .settings
        }),
        ("11d-settings-runtimes-old-macos", {
            $0.macOS = OperatingSystemVersion(majorVersion: 15, minorVersion: 5, patchVersion: 0)
            $0.route = .home
            $0.presented = .settings
        }),
        ("15e-variant-offer", {
            withGames($0)
            $0.route = .home
            $0.presented = .runSuggestion(RunSuggestionOffer(
                id: "1", gameName: "Sample Game One With A Long Title That Keeps Going", suggestion: .variant(.arm64)))
        }),
        ("15f-runtime-offer-d3d12", {
            withGames($0)
            $0.route = .home
            $0.presented = .runtimeOffer(RuntimeOffer(id: "1", gameName: "Sample Game One", variant: .cx,
                                                      reason: .needsD3D12))
        }),
        ("15g-runtime-offer-d3dmetal", {
            withGames($0)
            $0.route = .home
            $0.presented = .runtimeOffer(RuntimeOffer(id: "1", gameName: "The Witcher 3", variant: .cx,
                                                      reason: .needsD3DMetal))
        }),
        ("15h-runtime-offer-needs-newer-gluon", {
            withGames($0)
            $0.catalog = catalog(format: RuntimeMarker.format + 1)
            $0.route = .home
            $0.presented = .runtimeOffer(RuntimeOffer(id: "1", gameName: "Sample Game One", variant: .cx,
                                                      reason: .needsD3D12))
        }),
        ("15d-variant-change-confirm", {
            withGames($0)
            $0.route = .home
            $0.presented = .variantChange(VariantChange(appId: "1", gameName: "Sample Game One", variant: .arm64))
        }),
    ]
}
#endif
