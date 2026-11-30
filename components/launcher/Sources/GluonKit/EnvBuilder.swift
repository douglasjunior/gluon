import Foundation

public struct Backends: Equatable {
    public var d3d9: String, d3d11: String, d3d12: String
}

public enum EnvBuilder {
    public static let defaults = ["GLUON_D3D9": "wined3d", "GLUON_D3D11": "dxmt", "GLUON_D3D12": "d3dmetal"]

    public static func backend(_ name: String, _ env: [String: String]) -> String {
        (env[name] ?? defaults[name]!).lowercased()
    }

    /// Performance defaults. Every value can be overridden by exporting the variable first.
    public static func tune(ctx: Context, env: inout [String: String], ops: Ops) {
        // Defaults saved by Gluon.app (settings.json); explicit environment variables always win.
        let settings = LauncherSettings.load(ctx: ctx, env: env)
        if settings.overlayShim == false && env["GLUON_NO_OVERLAY_SHIM"] == nil { env["GLUON_NO_OVERLAY_SHIM"] = "1" }
        if settings.msync == false && env["GLUON_MSYNC"] == nil { env["GLUON_MSYNC"] = "0" }
        if settings.verboseLogging == true && env["GLUON_LOG"] == nil { env["GLUON_LOG"] = "1" }
        if env["WINEDEBUG"] == nil {
            switch env["GLUON_LOG"] ?? "" {
            case "1": env["WINEDEBUG"] = "err+all"
            case "2": env["WINEDEBUG"] = "err+all,fixme+all"
            default: env["WINEDEBUG"] = "-all"
            }
        }
        // Persistent DXMT shader cache outside the prefix, one directory per app id.
        let a = Context.appId(env)
        let app = a.isEmpty ? "default" : a
        let cache = FS.join(ctx.expand("Library/Caches/gluon/dxmt"), app)
        if env["DXMT_SHADER_CACHE_PATH"] == nil {
            do { try ops.makedirs(cache); env["DXMT_SHADER_CACHE_PATH"] = cache } catch {}
        }
        if env["DXMT_LOG_LEVEL"] == nil { env["DXMT_LOG_LEVEL"] = "error" }
        // msync (shipped by the CodeWeavers Wine base). GLUON_MSYNC=0 disables it; an explicit WINEMSYNC wins.
        if ctx.variant == "cx" && env["WINEMSYNC"] == nil && (env["GLUON_MSYNC"] ?? "1") != "0" {
            env["WINEMSYNC"] = "1"
        }
    }

    /// tune + quirks + backend selection + dll overrides + library paths. Mirrors build_env in launcher/gluon.
    public static func build(ctx: Context, env input: [String: String], args: [String], ops: Ops) -> (env: [String: String], backends: Backends) {
        var env = input
        tune(ctx: ctx, env: &env, ops: ops)
        Quirks.apply(ctx: ctx, env: &env, args: args, ops: ops)
        let lib = ctx.lib, gptk = ctx.gptk
        var overrides: [String] = []
        var dllpath: [String] = []
        var d3d9 = backend("GLUON_D3D9", env), d3d11 = backend("GLUON_D3D11", env), d3d12 = backend("GLUON_D3D12", env)
        let icd = FS.join(lib, "vulkan", "kosmickrisp_icd.json")
        let haveVk = FS.exists(icd) || FS.exists(FS.join(lib, "libMoltenVK.dylib"))
        if d3d9 == "dxvk" && !haveVk { d3d9 = "wined3d" }
        if ctx.variant == "upstream" {
            if d3d12 == "d3dmetal" {
                d3d12 = FS.exists(icd) ? "vkd3d" : "wined3d"
                ops.stderr("gluon: D3DMetal is not supported on the upstream Wine 11 variant, using \(d3d12) for D3D12 "
                           + "(use the default \"Gluon\" tool for D3DMetal)\n")
            }
            if d3d11 == "d3dmetal" {
                d3d11 = "dxmt"
                ops.stderr("gluon: D3DMetal is not supported on the upstream Wine 11 variant, using dxmt for D3D11\n")
            }
        }
        if d3d12 == "d3dmetal" && !FS.isDir(gptk) {
            ops.stderr("gluon: GPTK not imported, falling back to vkd3d for D3D12\n")
            d3d12 = "vkd3d"
        }
        if d3d11 == "d3dmetal" && !FS.isDir(gptk) { d3d11 = "dxmt" }
        env["GLUON_RESOLVED"] = "\(d3d9),\(d3d11),\(d3d12)"

        switch d3d11 {
        case "dxmt":
            dllpath.append(FS.join(lib, "dxmt"))
            overrides += ["d3d11=b", "d3d10core=b", "dxgi=b", "winemetal=b"]
        case "d3dmetal":
            dllpath.append(FS.join(gptk, "wine"))
            overrides += ["d3d11=b", "dxgi=b"]
        case "dxvk":
            dllpath.append(FS.join(lib, "wined3d"))
            overrides += ["d3d11=n,b", "d3d10core=n,b", "dxgi=n,b"]
        default:
            dllpath.append(FS.join(lib, "wined3d"))
        }
        overrides += d3d9 == "dxvk" ? ["d3d9=n,b"] : ["d3d9=b"]
        if d3d12 == "vkd3d" {
            overrides += ["d3d12=n,b", "d3d12core=n,b"]
        } else if d3d12 == "d3dmetal" {
            dllpath.append(FS.join(gptk, "wine"))
            overrides += ["d3d12=b", "d3d12core=b"]
        }

        if !dllpath.isEmpty {
            if let e = env["WINEDLLPATH"], !e.isEmpty { env["WINEDLLPATH"] = (dllpath + [e]).joined(separator: ":") }
            else { env["WINEDLLPATH"] = dllpath.joined(separator: ":") }
        }
        overrides += ["lsteamclient=b", "steamclient=b", "steamclient64=b"]
        // No freetype in the Wine build: winedbg would loop spawning conhost.exe on a crash.
        if !(env["WINEDLLOVERRIDES"] ?? "").contains("winedbg") { overrides += ["winedbg.exe=d"] }
        // No Mono/Gecko is shipped; without this prefix updates and first boot hang waiting for the installer prompt.
        overrides += ["mscoree,mshtml="]
        env["WINEDLLOVERRIDES"] = overrides.joined(separator: ";") + ";" + (env["WINEDLLOVERRIDES"] ?? "")
        if FS.exists(icd) { env["VK_DRIVER_FILES"] = icd }
        let gptkExt = FS.join(gptk, "external")
        var steamMac = env["STEAM_COMPAT_CLIENT_INSTALL_PATH"] ?? ""
        if steamMac.isEmpty || !FS.isFile(FS.join(steamMac, "steamclient.dylib")) {
            var found = false
            let bases = (steamMac.isEmpty ? [] : [steamMac]) + [ctx.expand("Library/Application Support/Steam")]
            for base in bases {
                let cand = FS.join(base, "Steam.AppBundle", "Steam", "Contents", "MacOS")
                if FS.isFile(FS.join(cand, "steamclient.dylib")) {
                    steamMac = cand
                    env["STEAM_COMPAT_CLIENT_INSTALL_PATH"] = cand
                    found = true
                    break
                }
            }
            if !found { steamMac = "" }
        }
        let libPaths = [lib] + (FS.isDir(gptkExt) ? [gptkExt] : []) + (steamMac.isEmpty ? [] : [steamMac])
        env["DYLD_FALLBACK_LIBRARY_PATH"] = libPaths.joined(separator: ":") + ":" + (env["DYLD_FALLBACK_LIBRARY_PATH"] ?? "")
        if FS.isDir(gptkExt) {
            env["DYLD_FALLBACK_FRAMEWORK_PATH"] = gptkExt + ":" + (env["DYLD_FALLBACK_FRAMEWORK_PATH"] ?? "")
        }
        // Steam overlay on D3DMetal 4 / HDR: NotProton's overlay shim. A user-set NOTPROTON_OVERLAY_SHIM wins.
        let shim = FS.join(lib, "libgluon_overlay_shim.dylib")
        let ins = env["STEAM_DYLD_INSERT_LIBRARIES"] ?? ""
        if !ins.isEmpty && (env["GLUON_NO_OVERLAY_SHIM"] ?? "").isEmpty && env["NOTPROTON_OVERLAY_SHIM"] == nil && FS.isFile(shim) {
            env["NOTPROTON_OVERLAY_SHIM"] = shim
        }
        // Overlay GL fix: cheap glBufferSubData for Valve's overlay on OpenGL games. GLUON_OVERLAY_GLFIX=0 opts out.
        let glfix = FS.join(lib, "libgluon_overlay_glfix.dylib")
        if !ins.isEmpty && env["GLUON_OVERLAY_GLFIX"] != "0" && FS.isFile(glfix) && !ins.contains(glfix) {
            env["STEAM_DYLD_INSERT_LIBRARIES"] = ins + ":" + glfix
        }
        if let compat = env["STEAM_COMPAT_DATA_PATH"], !compat.isEmpty {
            env["WINEPREFIX"] = FS.join(compat, "pfx")
        }
        return (env, Backends(d3d9: d3d9, d3d11: d3d11, d3d12: d3d12))
    }
}
