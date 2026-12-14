import Foundation
import GluonKit
import GluonCore

/// How the app names and describes each runtime.
extension WineVariant {
    var title: String {
        switch self {
        case .cx: return L("Rosetta (x86)")
        case .arm64: return L("ARM native (FEX)")
        }
    }

    var summary: String {
        switch self {
        case .cx: return L("Runs games the way most Windows games expect, through Apple's Rosetta.")
        case .arm64: return L("Runs games on the Apple chip directly, without Rosetta.")
        }
    }

    /// Short facts for the choice cards, the good ones first.
    var traits: [String] {
        switch self {
        case .cx:
            return [L("Works with the most games"), L("DirectX 12 through Apple's toolkit"), L("Needs Rosetta")]
        case .arm64:
            return [L("No Rosetta needed"), L("Needed by some DRM, such as Denuvo"),
                    L("Experimental: no DirectX 12 yet")]
        }
    }

    /// "Needs macOS 26" when the runtime cannot run on this macOS, else nil.
    func unsupportedNote(on macOS: OperatingSystemVersion) -> String? {
        isSupported(on: macOS) ? nil : L("Needs macOS %@", minimumMacOS.shortText)
    }

    /// The chip side of the runtime, as a sentence names what it lacks: "No DirectX 12 on ARM yet".
    private var architectureName: String {
        switch self {
        case .cx: return "x86"
        case .arm64: return "ARM"
        }
    }

    /// Why a game that needs DirectX 12 (or not) cannot be put on this runtime: "Needs macOS 26", else "No DirectX 12
    /// on ARM yet". Nil when it can. The rule is `WineVariant.runs`.
    func unavailableNote(on macOS: OperatingSystemVersion, needsD3D12: Bool) -> String? {
        if let note = unsupportedNote(on: macOS) { return note }
        return runs(needingD3D12: needsD3D12, on: macOS) ? nil : L("No DirectX 12 on %@ yet", architectureName)
    }

    /// The name in a menu, which cannot show the note in a separate view.
    func menuTitle(on macOS: OperatingSystemVersion, needsD3D12: Bool) -> String {
        unavailableNote(on: macOS, needsD3D12: needsD3D12).map { "\(title) (\($0))" } ?? title
    }

    /// The card's badge; nil when the runtime needs none.
    var badge: String? {
        switch self {
        case .cx: return nil
        case .arm64: return L("Experimental")
        }
    }
}

extension RuntimeInstallPhase {
    var detail: String {
        switch self {
        case .downloading(let received, let total):
            return L("Downloading… %@ of %@", RuntimeSize.text(received), RuntimeSize.text(total))
        case .verifying: return L("Checking the download…")
        case .unpacking: return L("Unpacking…")
        }
    }
}

enum RuntimeSize {
    static func text(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}
