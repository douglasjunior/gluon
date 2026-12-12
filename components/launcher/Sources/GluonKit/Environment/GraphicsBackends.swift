import Foundation

/// A graphics backend a Direct3D generation can be routed to (the values of GLUON_D3D9 / GLUON_D3D11 / GLUON_D3D12).
enum Backend: String {
    case wined3d
    case dxmt
    case d3dmetal
    case dxvk
    case vkd3d
}

/// The Wine build the runtime was made from (`share/gluon/variant`).
public enum WineVariant: String {
    /// CodeWeavers base, with msync and D3DMetal support.
    case codeWeavers = "cx"
    /// WineHQ Wine 11: no msync, no D3DMetal.
    case upstream
}

/// The backend chosen for each Direct3D generation.
struct Backends: Equatable {
    var d3d9: Backend
    var d3d11: Backend
    var d3d12: Backend

    /// "d3d9,d3d11,d3d12", as GLUON_RESOLVED reports them.
    var summary: String { "\(d3d9.rawValue),\(d3d11.rawValue),\(d3d12.rawValue)" }

    /// What the user (or a quirk) asked for: each variable if set to a backend its generation supports
    /// (case-insensitive), else Gluon's default. Any other value gets a notice and the default; an empty one counts
    /// as unset.
    static func requested(env: [String: String]) -> (backends: Backends, notices: [String]) {
        var notices: [String] = []
        func choice(_ generation: Direct3DGeneration) -> Backend {
            guard let raw = env.nonEmpty(generation.envKey) else { return generation.defaultBackend }
            if let backend = Backend(rawValue: raw.lowercased()), generation.supported.contains(backend) {
                return backend
            }
            notices.append("gluon: \(generation.envKey)=\(raw) is not a \(generation.name) backend, "
                           + "using \(generation.defaultBackend.rawValue)\n")
            return generation.defaultBackend
        }
        let backends = Backends(d3d9: choice(.d3d9), d3d11: choice(.d3d11), d3d12: choice(.d3d12))
        return (backends, notices)
    }
}

/// What each Direct3D generation can use, in one table.
struct Direct3DGeneration {
    let name: String
    let envKey: String
    let keyPath: WritableKeyPath<Backends, Backend>
    let supported: [Backend]
    let defaultBackend: Backend
    /// Tried in order when the requested backend cannot run here; the last one always can.
    let fallbacks: [Backend]

    static let d3d9 = Direct3DGeneration(name: "D3D9", envKey: EnvKey.d3d9, keyPath: \.d3d9,
                                         supported: [.wined3d, .dxvk], defaultBackend: .wined3d, fallbacks: [.wined3d])
    static let d3d11 = Direct3DGeneration(name: "D3D11", envKey: EnvKey.d3d11, keyPath: \.d3d11,
                                          supported: [.dxmt, .d3dmetal, .dxvk, .wined3d], defaultBackend: .dxmt,
                                          fallbacks: [.dxmt])
    static let d3d12 = Direct3DGeneration(name: "D3D12", envKey: EnvKey.d3d12, keyPath: \.d3d12,
                                          supported: [.d3dmetal, .vkd3d, .wined3d], defaultBackend: .d3dmetal,
                                          fallbacks: [.vkd3d, .wined3d])
    static let all = [d3d9, d3d11, d3d12]
}

/// Pure decision of which backends can actually run, given what the installation provides.
enum BackendSelection {
    struct Capabilities {
        var variant: WineVariant
        /// lib/vulkan/kosmickrisp_icd.json is present: the Vulkan 1.3 driver vkd3d-proton needs.
        var hasKosmicKrispICD: Bool
        /// A Vulkan driver (KosmicKrisp ICD or MoltenVK) is available, which DXVK needs.
        var hasVulkanDriver: Bool
        /// The user imported the Game Porting Toolkit.
        var hasGPTK: Bool
        /// The architecture of the program being launched. D3DMetal ships 64-bit DLLs only.
        var program: ProgramArchitecture
    }

    struct Outcome: Equatable {
        var backends: Backends
        /// Messages for stderr, in the order they must be printed.
        var notices: [String]
    }

    /// Why backend cannot run here, or nil when it can.
    static func unavailability(of backend: Backend, _ caps: Capabilities) -> String? {
        switch backend {
        case .wined3d, .dxmt:
            return nil
        case .d3dmetal:
            if caps.variant == .upstream { return "D3DMetal is not supported on the Wine 11 variant" }
            if caps.program == .x86 { return "D3DMetal has no 32-bit support" }
            return caps.hasGPTK ? nil : "GPTK not imported"
        case .dxvk:
            return caps.hasVulkanDriver ? nil : "no Vulkan driver available"
        case .vkd3d:
            return caps.hasKosmicKrispICD ? nil : "no Vulkan 1.3 driver (KosmicKrisp) available"
        }
    }

    static func resolve(requested: Backends, capabilities caps: Capabilities) -> Outcome {
        var backends = requested
        var notices: [String] = []
        for generation in Direct3DGeneration.all {
            let asked = backends[keyPath: generation.keyPath]
            guard let reason = unavailability(of: asked, caps) else { continue }
            let chosen = generation.fallbacks.first { unavailability(of: $0, caps) == nil } ?? .wined3d
            backends[keyPath: generation.keyPath] = chosen
            notices.append("gluon: \(reason), using \(chosen.rawValue) for \(generation.name)\n")
        }
        return Outcome(backends: backends, notices: notices)
    }
}

/// Pure translation of the chosen backends into Wine's DLL search path and DLL overrides.
struct DllRouting: Equatable {
    var dllPath: [String]
    var overrides: [String]

    static func make(backends: Backends, lib: String, gptk: String) -> DllRouting {
        var dllPath: [String] = []
        var overrides: [String] = []

        switch backends.d3d11 {
        case .dxmt:
            dllPath.append(FileSystem.join(lib, "dxmt"))
            overrides += ["d3d11=b", "d3d10core=b", "dxgi=b", "winemetal=b"]
        case .d3dmetal:
            // Wine's builtin DLL search is per architecture and the GPTK ships x86_64-windows only. Searching it
            // first gives 64-bit processes D3DMetal's d3d11 and dxgi; a 32-bit process finds no i386 directory there
            // and falls through to DXMT's. The two extra overrides are DXMT's i386 needs. Neither changes a 64-bit
            // process: the GPTK has no d3d10core.dll or winemetal.dll, so those names already resolve from the DXMT
            // directory on the path, and "builtin" only rules out a native copy that is not installed in the prefix.
            dllPath += [FileSystem.join(gptk, "wine"), FileSystem.join(lib, "dxmt")]
            overrides += ["d3d11=b", "dxgi=b", "d3d10core=b", "winemetal=b"]
        case .dxvk:
            dllPath.append(FileSystem.join(lib, "wined3d"))
            overrides += ["d3d11=n,b", "d3d10core=n,b", "dxgi=n,b"]
        case .wined3d, .vkd3d:
            dllPath.append(FileSystem.join(lib, "wined3d"))
        }

        overrides += backends.d3d9 == .dxvk ? ["d3d9=n,b"] : ["d3d9=b"]

        switch backends.d3d12 {
        case .vkd3d:
            overrides += ["d3d12=n,b", "d3d12core=n,b"]
        case .d3dmetal:
            let gptkWine = FileSystem.join(gptk, "wine")
            if !dllPath.contains(gptkWine) { dllPath.append(gptkWine) }
            overrides += ["d3d12=b", "d3d12core=b"]
        case .wined3d, .dxmt, .dxvk:
            break
        }
        return DllRouting(dllPath: dllPath, overrides: overrides)
    }
}
