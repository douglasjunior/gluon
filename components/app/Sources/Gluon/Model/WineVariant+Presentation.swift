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

    /// Short facts for the choice cards, the good ones first. What the runtime lacks follows from its properties, so
    /// a runtime that gains Direct3D 12 or stops needing Rosetta loses the line by itself.
    var traits: [String] {
        var good: [String] = []
        if !needsRosetta { good.append(L("No Rosetta needed")) }
        switch self {
        case .cx: good.append(L("Works with the most games"))
        // Some DRM needs the x86 debug registers, which only this runtime gives a game; Gluon does not detect DRM.
        case .arm64: good.append(L("Needed by some DRM, such as Denuvo"))
        }
        if supportsD3DMetal { good.append(L("DirectX 12 through Apple's toolkit")) }
        var lacks: [String] = []
        if !supportsD3D12 { lacks.append(L("No DirectX 12 yet")) }
        if needsRosetta { lacks.append(L("Needs Rosetta")) }
        return good + lacks
    }

    /// For a runtime that lacks DirectX 12, where its DirectX 12 games run instead on this macOS: "With ARM native
    /// (FEX) as the default, these games run with Rosetta (x86)." Nil for a runtime that has it, or when none runs
    /// them here.
    func directXNote(on macOS: OperatingSystemVersion) -> String? {
        guard !satisfies(.direct3D12), let other = WineVariant.replacement(requiring: .direct3D12, on: macOS)
        else { return nil }
        return L("With %@ as the default, these games run with %@.", title, other.title)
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

    /// Why a game that requires `requirement` cannot be put on this runtime: "Needs macOS 26", "No DirectX 12 on ARM
    /// yet" or "No D3DMetal on ARM". Nil when it can. The rule is `WineVariant.runs`.
    func unavailableNote(on macOS: OperatingSystemVersion, requirement: RuntimeRequirement) -> String? {
        if let note = unsupportedNote(on: macOS) { return note }
        guard !satisfies(requirement) else { return nil }
        switch requirement {
        case .none: return nil
        case .direct3D12: return L("No DirectX 12 on %@ yet", architectureName)
        case .d3dMetal: return L("No D3DMetal on %@", architectureName)
        }
    }

    /// The name in a menu, which cannot show the note in a separate view. A dash keeps it apart from the parentheses
    /// the title already has.
    func menuTitle(on macOS: OperatingSystemVersion, requirement: RuntimeRequirement) -> String {
        unavailableNote(on: macOS, requirement: requirement).map { "\(title) — \($0)" } ?? title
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
        case .checkingSignature: return L("Checking the signature…")
        }
    }
}

enum RuntimeSize {
    static func text(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}
