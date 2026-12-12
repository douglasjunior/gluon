/* Shader compiler and reflection test, no GPU needed: compiles SM4 vertex and pixel shaders the way a Direct3D 10 game of
 * the 2007 era does (d3dcompiler_33's D3DCompileFromMemory with the backwards-compatibility flag, and d3d10.dll's
 * D3D10CompileShader), using `half` arithmetic and an SV_ClipDistance output as such games do, then reflects the
 * bytecode with D3D10ReflectShader and with d3dcompiler_33's D3DReflectCode (the Direct3D 10 interface, as d3dx10_33
 * asks for it) and checks that every description, binding and name reported is filled in. Exits 0 if all of it works.
 * BioShock (D3D10 mode) compiles its shaders at run time and gets no bytecode when the compiler rejects them. */
#define COBJMACROS
#include <d3d10.h>
#include <d3d10shader.h>
#include <stdio.h>
#include <string.h>

static const char shader_source[] =
    "cbuffer PerFrame : register(b0)\n"
    "{\n"
    "    float4x4 world_view_proj;\n"
    "    float4 light_dir[2];\n"
    "    float  scale;\n"
    "};\n"
    "cbuffer PerMaterial : register(b1)\n"
    "{\n"
    "    float4 tint;\n"
    "    int    flags;\n"
    "};\n"
    "Texture2D diffuse_map : register(t0);\n"
    "SamplerState linear_sampler : register(s0);\n"
    "struct VSIn { float3 pos : POSITION; float2 uv : TEXCOORD0; float3 normal : NORMAL; };\n"
    "struct VSOut { float4 pos : SV_Position; float2 uv : TEXCOORD0; float light : TEXCOORD1; };\n"
    "struct VSOut_clip { float4 pos : SV_Position; float2 uv : TEXCOORD0; float light : TEXCOORD1; float clip : SV_ClipDistance; };\n"
    "VSOut vs_main(VSIn i)\n"
    "{\n"
    "    VSOut o;\n"
    "    o.pos = mul(float4(i.pos * scale, 1.0), world_view_proj);\n"
    "    o.uv = i.uv;\n"
    "    o.light = saturate(dot(i.normal, light_dir[0].xyz)) + saturate(dot(i.normal, light_dir[1].xyz));\n"
    "    return o;\n"
    "}\n"
    "VSOut_clip vs_clip(VSIn i)\n"
    "{\n"
    "    VSOut_clip o;\n"
    "    VSOut b = vs_main(i);\n"
    "    o.pos = b.pos;\n"
    "    o.uv = b.uv;\n"
    "    o.light = b.light;\n"
    "    o.clip = dot(i.pos, light_dir[1].xyz);\n"
    "    return o;\n"
    "}\n"
    "float4 ps_main(VSOut i) : SV_Target\n"
    "{\n"
    "    half4 c = (half4)diffuse_map.Sample(linear_sampler, i.uv);\n"
    "    half4 t = (half4)tint;\n"
    "    return (float4)(-c * t * (half)i.light + t * (half)flags - c / (half)scale);\n"
    "}\n";

typedef HRESULT (WINAPI *reflect_code_fn)(const void *, SIZE_T, const GUID *, void **);
typedef HRESULT (WINAPI *compile_33_fn)(const void *, SIZE_T, const char *, const D3D10_SHADER_MACRO *, ID3D10Include *,
                                        const char *, const char *, UINT, UINT, ID3D10Blob **, ID3D10Blob **);

static int failures;

#define CHECK(cond, ...) \
    do { if (!(cond)) { printf("FAIL %s: ", what); printf(__VA_ARGS__); putchar('\n'); failures++; } } while (0)

static void check_type(const char *what, ID3D10ShaderReflectionType *type)
{
    D3D10_SHADER_TYPE_DESC desc;
    CHECK(type != NULL, "variable has no type");
    if (!type) return;
    memset(&desc, 0xcc, sizeof(desc));
    CHECK(SUCCEEDED(ID3D10ShaderReflectionType_GetDesc(type, &desc)), "type GetDesc failed");
    CHECK(desc.Columns > 0 && desc.Rows > 0, "type is %ux%u", desc.Rows, desc.Columns);
}

static void check_cbuffer(const char *what, ID3D10ShaderReflectionConstantBuffer *cb, const char *name,
                          UINT min_variables, UINT min_size)
{
    D3D10_SHADER_BUFFER_DESC desc;
    UINT i;
    CHECK(cb != NULL, "constant buffer %s is NULL", name);
    if (!cb) return;
    memset(&desc, 0xcc, sizeof(desc));
    CHECK(SUCCEEDED(ID3D10ShaderReflectionConstantBuffer_GetDesc(cb, &desc)), "cbuffer %s GetDesc failed", name);
    CHECK(desc.Name && !strcmp(desc.Name, name), "cbuffer name %s, expected %s", desc.Name ? desc.Name : "(null)", name);
    CHECK(desc.Type == D3D10_CT_CBUFFER, "cbuffer %s type %u", name, desc.Type);
    CHECK(desc.Variables >= min_variables, "cbuffer %s has %u variables, expected %u", name, desc.Variables,
          min_variables);
    CHECK(desc.Size >= min_size, "cbuffer %s size %u, expected at least %u", name, desc.Size, min_size);
    for (i = 0; i < desc.Variables; i++)
    {
        ID3D10ShaderReflectionVariable *var = ID3D10ShaderReflectionConstantBuffer_GetVariableByIndex(cb, i);
        D3D10_SHADER_VARIABLE_DESC vd;
        CHECK(var != NULL, "cbuffer %s variable %u is NULL", name, i);
        if (!var) continue;
        memset(&vd, 0xcc, sizeof(vd));
        CHECK(SUCCEEDED(ID3D10ShaderReflectionVariable_GetDesc(var, &vd)), "variable %u GetDesc failed", i);
        CHECK(vd.Name && vd.Name[0], "cbuffer %s variable %u has no name", name, i);
        CHECK(vd.Size > 0, "variable %s has size 0", vd.Name ? vd.Name : "?");
        check_type(what, ID3D10ShaderReflectionVariable_GetType(var));
        if (vd.Name)
        {
            ID3D10ShaderReflectionVariable *by_name = ID3D10ShaderReflectionConstantBuffer_GetVariableByName(cb, vd.Name);
            D3D10_SHADER_VARIABLE_DESC vd2;
            memset(&vd2, 0, sizeof(vd2));
            CHECK(SUCCEEDED(ID3D10ShaderReflectionVariable_GetDesc(by_name, &vd2)) && vd2.Name
                  && !strcmp(vd2.Name, vd.Name), "GetVariableByName(%s) does not find the variable", vd.Name);
        }
    }
}

static void check_reflection(const char *what, ID3D10ShaderReflection *refl, int pixel, int clip)
{
    D3D10_SHADER_DESC desc;
    UINT i;
    memset(&desc, 0xcc, sizeof(desc));
    CHECK(SUCCEEDED(ID3D10ShaderReflection_GetDesc(refl, &desc)), "GetDesc failed");
    CHECK(desc.Version >> 16 == (pixel ? 0 : 1),
          "version 0x%08x is not a %s shader", desc.Version, pixel ? "pixel" : "vertex");
    CHECK(desc.Creator && desc.Creator[0], "Creator is empty");
    CHECK(desc.ConstantBuffers == 1u || desc.ConstantBuffers == 2,
          "%u constant buffers", desc.ConstantBuffers);
    CHECK(desc.BoundResources >= (pixel ? 3u : 1u), "%u bound resources", desc.BoundResources);
    CHECK(desc.InputParameters == (pixel ? 3u : 3u), "%u input parameters", desc.InputParameters);
    CHECK(desc.OutputParameters == (pixel ? 1u : clip ? 4u : 3u), "%u output parameters", desc.OutputParameters);
    CHECK(desc.InstructionCount > 0, "InstructionCount is 0");
    CHECK(desc.TempRegisterCount > 0, "TempRegisterCount is 0");

    for (i = 0; i < desc.ConstantBuffers; i++)
    {
        ID3D10ShaderReflectionConstantBuffer *cb = ID3D10ShaderReflection_GetConstantBufferByIndex(refl, i);
        D3D10_SHADER_BUFFER_DESC bd;
        CHECK(cb != NULL, "constant buffer %u is NULL", i);
        if (!cb) continue;
        memset(&bd, 0, sizeof(bd));
        CHECK(SUCCEEDED(ID3D10ShaderReflectionConstantBuffer_GetDesc(cb, &bd)) && bd.Name, "cbuffer %u has no name", i);
        if (!bd.Name) continue;
        CHECK(ID3D10ShaderReflection_GetConstantBufferByName(refl, bd.Name) != NULL, "ByName(%s) is NULL", bd.Name);
        if (!strcmp(bd.Name, "PerFrame")) check_cbuffer(what, cb, "PerFrame", 1, 4);
        else if (!strcmp(bd.Name, "PerMaterial")) check_cbuffer(what, cb, "PerMaterial", 1, 16);
        else CHECK(0, "unexpected constant buffer %s", bd.Name);
    }

    for (i = 0; i < desc.BoundResources; i++)
    {
        D3D10_SHADER_INPUT_BIND_DESC bd;
        memset(&bd, 0xcc, sizeof(bd));
        CHECK(SUCCEEDED(ID3D10ShaderReflection_GetResourceBindingDesc(refl, i, &bd)), "binding %u failed", i);
        CHECK(bd.Name && bd.Name[0], "binding %u has no name", i);
        CHECK(bd.BindCount >= 1, "binding %u BindCount %u", i, bd.BindCount);
    }

    for (i = 0; i < desc.InputParameters; i++)
    {
        D3D10_SIGNATURE_PARAMETER_DESC pd;
        memset(&pd, 0xcc, sizeof(pd));
        CHECK(SUCCEEDED(ID3D10ShaderReflection_GetInputParameterDesc(refl, i, &pd)), "input %u failed", i);
        CHECK(pd.SemanticName && pd.SemanticName[0], "input %u has no semantic name", i);
        CHECK(pd.Mask != 0xcc && pd.Mask != 0, "input %u has no component mask", i);
    }
    for (i = 0; i < desc.OutputParameters; i++)
    {
        D3D10_SIGNATURE_PARAMETER_DESC pd;
        memset(&pd, 0xcc, sizeof(pd));
        CHECK(SUCCEEDED(ID3D10ShaderReflection_GetOutputParameterDesc(refl, i, &pd)), "output %u failed", i);
        CHECK(pd.SemanticName && pd.SemanticName[0], "output %u has no semantic name", i);
        if (pd.SemanticName && !strcmp(pd.SemanticName, "SV_ClipDistance"))
        {
            UINT j;
            CHECK(pd.SystemValueType == D3D10_NAME_CLIP_DISTANCE, "clip distance has system value %u", pd.SystemValueType);
            /* Direct3D 10 wants a clip distance alone in its register. */
            for (j = 0; j < desc.OutputParameters; j++)
            {
                D3D10_SIGNATURE_PARAMETER_DESC other;
                if (j != i && SUCCEEDED(ID3D10ShaderReflection_GetOutputParameterDesc(refl, j, &other)))
                    CHECK(other.Register != pd.Register, "clip distance shares register %u with %s", pd.Register,
                          other.SemanticName ? other.SemanticName : "?");
            }
        }
    }
}

static void reflect_all(const char *what_prefix, ID3D10Blob *code, int pixel, int clip, HMODULE d3d10,
                        HMODULE compiler)
{
    char what[128];
    ID3D10ShaderReflection *refl;
    HRESULT hr;
    reflect_code_fn reflect_code = (reflect_code_fn)(void *)GetProcAddress(compiler, "D3DReflectCode");
    HRESULT (WINAPI *d3d10_reflect)(const void *, SIZE_T, ID3D10ShaderReflection **) =
        (void *)GetProcAddress(d3d10, "D3D10ReflectShader");

    snprintf(what, sizeof(what), "%s D3D10ReflectShader", what_prefix);
    refl = NULL;
    hr = d3d10_reflect(ID3D10Blob_GetBufferPointer(code), ID3D10Blob_GetBufferSize(code), &refl);
    CHECK(SUCCEEDED(hr) && refl, "hr 0x%08lx", (unsigned long)hr);
    if (refl) { check_reflection(what, refl, pixel, clip); ID3D10ShaderReflection_Release(refl); }

    /* d3dx10_33 reflects through d3dcompiler_33's D3DReflectCode, asking for the Direct3D 10 interface. */
    snprintf(what, sizeof(what), "%s D3DReflectCode", what_prefix);
    refl = NULL;
    hr = reflect_code(ID3D10Blob_GetBufferPointer(code), ID3D10Blob_GetBufferSize(code),
                      &IID_ID3D10ShaderReflection, (void **)&refl);
    CHECK(SUCCEEDED(hr) && refl, "hr 0x%08lx", (unsigned long)hr);
    if (refl) { check_reflection(what, refl, pixel, clip); ID3D10ShaderReflection_Release(refl); }
}

int main(void)
{
    HMODULE d3d10 = LoadLibraryA("d3d10.dll"), compiler = LoadLibraryA("d3dcompiler_33.dll");
    compile_33_fn compile_33;
    static const struct { const char *entry, *profile; int pixel, clip; } stages[] = {
        {"vs_main", "vs_4_0", 0, 0}, {"vs_clip", "vs_4_0", 0, 1}, {"ps_main", "ps_4_0", 1, 0},
    };
    unsigned int s, path;

    if (!d3d10 || !compiler) { puts("LoadLibrary d3d10.dll or d3dcompiler_33.dll failed"); return 1; }
    compile_33 = (compile_33_fn)(void *)GetProcAddress(compiler, "D3DCompileFromMemory");
    if (!compile_33) { puts("d3dcompiler_33.D3DCompileFromMemory not found"); return 1; }

    for (s = 0; s < sizeof(stages) / sizeof(stages[0]); s++)
    {
        /* path 0: d3d10.dll, path 1: d3dcompiler_33.dll with the flags d3dx10_33 passes */
        for (path = 0; path < 2; path++)
        {
            ID3D10Blob *code = NULL, *errors = NULL;
            char what[64];
            HRESULT hr;
            snprintf(what, sizeof(what), "%s via %s", stages[s].entry, path ? "d3dcompiler_33" : "D3D10CompileShader");
            if (path)
                hr = compile_33(shader_source, sizeof(shader_source) - 1, "test.hlsl", NULL, NULL, stages[s].entry,
                                stages[s].profile, 0x1000, 0, &code, &errors);
            else
                hr = D3D10CompileShader(shader_source, sizeof(shader_source) - 1, "test.hlsl", NULL, NULL,
                                        stages[s].entry, stages[s].profile, 0, &code, &errors);
            if (FAILED(hr) || !code)
            {
                printf("FAIL %s: compile hr 0x%08lx %s\n", what, (unsigned long)hr,
                       errors ? (char *)ID3D10Blob_GetBufferPointer(errors) : "");
                failures++;
                continue;
            }
            reflect_all(what, code, stages[s].pixel, stages[s].clip, d3d10, compiler);
            ID3D10Blob_Release(code);
            if (errors) ID3D10Blob_Release(errors);
        }
    }
    printf("%s\n", failures ? "reflection incomplete" : "reflection ok");
    return failures != 0;
}
