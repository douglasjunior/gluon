import Foundation

/// Names of the graphics backends a title can be routed to (values of GLUON_D3D9 / GLUON_D3D11 / GLUON_D3D12).
enum Backend {
    static let wined3d = "wined3d"
    static let dxmt = "dxmt"
    static let d3dmetal = "d3dmetal"
    static let dxvk = "dxvk"
    static let vkd3d = "vkd3d"
}

/// The backend chosen for each Direct3D generation.
struct Backends: Equatable {
    var d3d9: String
    var d3d11: String
    var d3d12: String

    /// What the user (or a quirk) asked for: the environment variable if set, else Gluon's default. Lowercased.
    static func requested(env: [String: String]) -> Backends {
        func value(_ key: String, default fallback: String) -> String { (env[key] ?? fallback).lowercased() }
        return Backends(d3d9: value(EnvKey.d3d9, default: Backend.wined3d),
                        d3d11: value(EnvKey.d3d11, default: Backend.dxmt),
                        d3d12: value(EnvKey.d3d12, default: Backend.d3dmetal))
    }
}

/// Pure decision of which backends can actually run, given what the installation provides.
enum BackendSelection {
    struct Capabilities {
        var variant: String
        /// lib/vulkan/kosmickrisp_icd.json is present.
        var hasKosmicKrispICD: Bool
        /// A Vulkan driver (KosmicKrisp ICD or MoltenVK) is available, which DXVK needs.
        var hasVulkanDriver: Bool
        /// The user imported the Game Porting Toolkit.
        var hasGPTK: Bool
    }

    struct Outcome: Equatable {
        var backends: Backends
        /// Messages for stderr, in the order they must be printed.
        var notices: [String]
    }

    static func resolve(requested: Backends, capabilities caps: Capabilities) -> Outcome {
        var backends = requested
        var notices: [String] = []

        if backends.d3d9 == Backend.dxvk && !caps.hasVulkanDriver {
            notices.append("gluon: no Vulkan driver available, falling back to wined3d for D3D9\n")
            backends.d3d9 = Backend.wined3d
        }

        if caps.variant == Context.Variant.upstream {
            if backends.d3d12 == Backend.d3dmetal {
                backends.d3d12 = caps.hasKosmicKrispICD ? Backend.vkd3d : Backend.wined3d
                notices.append("gluon: D3DMetal is not supported on the upstream Wine 11 variant, "
                               + "using \(backends.d3d12) for D3D12 (use the default \"Gluon\" tool for D3DMetal)\n")
            }
            if backends.d3d11 == Backend.d3dmetal {
                backends.d3d11 = Backend.dxmt
                notices.append("gluon: D3DMetal is not supported on the upstream Wine 11 variant, "
                               + "using dxmt for D3D11\n")
            }
        }

        if backends.d3d12 == Backend.d3dmetal && !caps.hasGPTK {
            notices.append("gluon: GPTK not imported, falling back to vkd3d for D3D12\n")
            backends.d3d12 = Backend.vkd3d
        }
        if backends.d3d11 == Backend.d3dmetal && !caps.hasGPTK {
            notices.append("gluon: GPTK not imported, falling back to dxmt for D3D11\n")
            backends.d3d11 = Backend.dxmt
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
        case Backend.dxmt:
            dllPath.append(FileSystem.join(lib, "dxmt"))
            overrides += ["d3d11=b", "d3d10core=b", "dxgi=b", "winemetal=b"]
        case Backend.d3dmetal:
            dllPath.append(FileSystem.join(gptk, "wine"))
            overrides += ["d3d11=b", "dxgi=b"]
        case Backend.dxvk:
            dllPath.append(FileSystem.join(lib, "wined3d"))
            overrides += ["d3d11=n,b", "d3d10core=n,b", "dxgi=n,b"]
        default:
            dllPath.append(FileSystem.join(lib, "wined3d"))
        }

        overrides += backends.d3d9 == Backend.dxvk ? ["d3d9=n,b"] : ["d3d9=b"]

        if backends.d3d12 == Backend.vkd3d {
            overrides += ["d3d12=n,b", "d3d12core=n,b"]
        } else if backends.d3d12 == Backend.d3dmetal {
            dllPath.append(FileSystem.join(gptk, "wine"))
            overrides += ["d3d12=b", "d3d12core=b"]
        }
        return DllRouting(dllPath: dllPath, overrides: overrides)
    }
}
