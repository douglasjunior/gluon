#include "core/enabler_config.h"
#include "core/enabler_status.h"
#include "features/compat_proto.h"
#include "features/env_filter.h"
#include "features/terminate_policy.h"
#include "features/webpatch_rules.h"
#include "locator/anchor_db.h"
#include "locator/macho_scan.h"
#include "tests/fixtures/arm64_snippets.h"

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static char *read_file_str(const char *path, size_t *out_len) {
    FILE *f = fopen(path, "rb");
    assert(f != NULL);
    fseek(f, 0, SEEK_END);
    long sz = ftell(f);
    assert(sz > 0);
    fseek(f, 0, SEEK_SET);
    char *buf = (char *)malloc((size_t)sz + 1);
    assert(buf != NULL);
    size_t n = fread(buf, 1, (size_t)sz, f);
    fclose(f);
    buf[n] = '\0';
    if (out_len) *out_len = n;
    return buf;
}

static void test_macho_scan(void) {
    const uint8_t cstrings[] = "hello\0CCompatManager::BIsCompatibilityToolEnabled\0tail\0";
    uint64_t vm = macho_find_cstring(cstrings, sizeof(cstrings) - 1, 0x20000, "BIsCompatibilityToolEnabled");
    assert(vm == 0); /* Must match full cstring, not substring. */
    vm = macho_find_cstring(cstrings, sizeof(cstrings) - 1, 0x20000, "CCompatManager::BIsCompatibilityToolEnabled");
    assert(vm == 0x20006);

    uint8_t text_buf[sizeof(k_arm64_test_insns)];
    for (size_t i = 0; i < sizeof(k_arm64_test_insns) / 4; i++) {
        uint32_t insn = k_arm64_test_insns[i];
        text_buf[i * 4 + 0] = (uint8_t)(insn & 0xffu);
        text_buf[i * 4 + 1] = (uint8_t)((insn >> 8) & 0xffu);
        text_buf[i * 4 + 2] = (uint8_t)((insn >> 16) & 0xffu);
        text_buf[i * 4 + 3] = (uint8_t)((insn >> 24) & 0xffu);
    }

    uint64_t pcs[4];
    size_t nx = macho_find_adrp_add_xrefs(text_buf, sizeof(text_buf), 0x10000, 0x20010, pcs, 4);
    assert(nx == 1);
    assert(pcs[0] == 0x1000c);

    uint64_t pro = macho_find_prologue_back(text_buf, sizeof(text_buf), 0x10000, pcs[0], 64);
    assert(pro == 0x10000);

    uint8_t rt = 0, rn = 0;
    uint32_t imm = 0;
    assert(macho_decode_ldrb_imm(k_arm64_test_insns[4], &rt, &rn, &imm));
    assert(rt == 8 && rn == 19 && imm == 0x810);

    uint64_t target = 0;
    assert(macho_decode_bl(k_arm64_test_insns[5], 0x10014, &target) && target == 0x10020);
    assert(macho_decode_mov_imm16(k_arm64_test_insns[6], &rt, &imm) && rt == 8 && imm == 2000);
    assert(macho_decode_b(k_arm64_test_insns[7], 0x10018 + 4, &target) && target == 0x10024);

    const uint8_t pat[] = { 0x08, 0xfa, 0x80, 0x52 };
    const uint8_t mask[] = { 0xff, 0xff, 0xff, 0xff };
    assert(macho_find_pattern(text_buf, sizeof(text_buf), pat, mask, 4) == 6 * 4);
}

static void test_anchor_db(void) {
    char *json = read_file_str("components/enabler/anchors/1794536281.json", NULL);
    AnchorDB db;
    assert(anchor_db_parse_json(json, &db));
    free(json);
    assert(db.schema_version == 1);
    assert(strcmp(db.steam_build, "1794536281") == 0);
    assert(strcmp(db.compat_enable_str, "CCompatManager::BIsCompatibilityToolEnabled") == 0);
    assert(db.compat_flag_offset_hint == 2064);
    assert(strcmp(db.oslist_override_str, "pTool != nullptr") == 0);
    assert(strcmp(db.terminate_step_str, "m_eCurStep >= k_EStepKillSoft && m_eCurStep <= k_EStepDone") == 0);
    assert(db.webpatch_anchor_count == 3);

    bool used_fallback = false;
    AnchorDB fb;
    anchor_db_load("/nonexistent/anchors", "9999999999", &fb, &used_fallback);
    assert(used_fallback == true);
    assert(strcmp(fb.compat_enable_str, "CCompatManager::BIsCompatibilityToolEnabled") == 0);
}

static void test_compat_proto(void) {
    /* GetCompatTools_Request { appid: 424840 } -> 08 88 f7 19 */
    const uint8_t get_req[] = { 0x08, 0x88, 0xf7, 0x19 };
    uint32_t appid = 0;
    assert(compat_proto_decode_get_tools_req(get_req, sizeof(get_req), &appid));
    assert(appid == 424840);

    /* SpecifyCompatTool_Request { appid: 292030, tool_name: "gluon_proton" } */
    const uint8_t spec_req[] = {
        0x08, 0xbe, 0xe9, 0x11,
        0x12, 0x0c, 'g','l','u','o','n','_','p','r','o','t','o','n'
    };
    char tool[64];
    assert(compat_proto_decode_specify_req(spec_req, sizeof(spec_req), &appid, tool, sizeof(tool)));
    assert(appid == 292030);
    assert(strcmp(tool, "gluon_proton") == 0);

    CompatToolEntry tools[1] = {{
        .name = "gluon_proton",
        .display_name = "Gluon",
        .is_default = true,
        .is_active = true,
        .is_legacy = false,
        .is_incompatible = false
    }};
    uint8_t resp[256];
    int rlen = compat_proto_encode_get_tools_resp(resp, sizeof(resp), tools, 1, "gluon_proton", "gluon_proton");
    assert(rlen > 0);
    /* Must contain tool name, display name, and field 3/4 identifiers. */
    assert(memmem(resp, (size_t)rlen, "gluon_proton", 12) != NULL);
    assert(memmem(resp, (size_t)rlen, "Gluon", 5) != NULL);
}

static void test_webpatch(void) {
    assert(webpatch_is_target_js_path("/Users/u/Steam/steamui/sp.js"));
    assert(webpatch_is_target_js_path("/Users/u/Steam/steamui/chunk-123.js"));
    assert(!webpatch_is_target_js_path("/Users/u/Steam/steamui/sp.css"));
    assert(!webpatch_is_target_js_path("/Users/u/other/sp.js"));

    AnchorDB db;
    anchor_db_init_defaults(&db, "1794536281");

    size_t len = 0;
    char *fixture = read_file_str("components/enabler/tests/fixtures/sp_compat_snippet.js", &len);
    char *out = NULL;
    size_t out_len = 0;
    WebpatchStats stats;
    assert(webpatch_apply(fixture, len, &db, &out, &out_len, &stats));
    assert(stats.anchors_matched == 3);
    assert(stats.patches_applied == 4);
    assert(strstr(out, "(0,h.CI)()") == NULL);
    assert(strstr(out, "(0,C.CI)()") == NULL);
    assert(strstr(out, "(!0)&&Rr.push") != NULL);
    assert(strstr(out, "visible:gr&&(!0)") != NULL);
    assert(strstr(out, "return(!0)?") != NULL);
    free(out);
    free(fixture);

    const char *unrelated = "console.log('hello steam');";
    assert(!webpatch_apply(unrelated, strlen(unrelated), &db, &out, &out_len, &stats));
    assert(stats.patches_applied == 0);
    assert(out == NULL);
}

static void test_env_filter(void) {
    char *env1[] = {
        "PATH=/usr/bin",
        "DYLD_INSERT_LIBRARIES=/tmp/libgluon_enabler.dylib",
        NULL
    };
    assert(env_filter_build("/Applications/Steam.app/Contents/MacOS/steam_osx", env1, "libgluon_enabler.dylib") == NULL);
    assert(env_filter_build("/tmp/Steam Helper", env1, "libgluon_enabler.dylib") == NULL);

    char *env_compat[] = {
        "PATH=/usr/bin",
        "STEAM_COMPAT_DATA_PATH=/tmp/pfx",
        "DYLD_INSERT_LIBRARIES=/tmp/gameoverlayrenderer.dylib:/tmp/libgluon_enabler.dylib",
        "STEAM_DYLD_INSERT_LIBRARIES=/tmp/libgluon_enabler.dylib:/tmp/libgluon_overlay_glfix.dylib",
        "DYLD_INSERT_LIBRARIES=/tmp/libgluon_enabler.dylib",
        NULL
    };
    char **res_compat = env_filter_build("/tmp/gluon", env_compat, "libgluon_enabler.dylib");
    assert(res_compat != NULL);
    assert(strcmp(res_compat[0], "PATH=/usr/bin") == 0);
    assert(strcmp(res_compat[1], "STEAM_COMPAT_DATA_PATH=/tmp/pfx") == 0);
    assert(strcmp(res_compat[2], "DYLD_INSERT_LIBRARIES=/tmp/gameoverlayrenderer.dylib") == 0);
    assert(strcmp(res_compat[3], "STEAM_DYLD_INSERT_LIBRARIES=/tmp/libgluon_overlay_glfix.dylib") == 0);
    assert(res_compat[4] == NULL);
    env_filter_free(res_compat);

    char *env_single[] = {
        "PATH=/usr/bin",
        "DYLD_INSERT_LIBRARIES=/tmp/libgluon_enabler.dylib",
        NULL
    };
    char **res_single = env_filter_build("/usr/bin/true", env_single, "libgluon_enabler.dylib");
    assert(res_single != NULL);
    assert(strcmp(res_single[0], "PATH=/usr/bin") == 0);
    assert(res_single[1] == NULL);
    env_filter_free(res_single);

    char *env_other[] = {
        "PATH=/usr/bin",
        "DYLD_INSERT_LIBRARIES=/tmp/a.dylib:/tmp/libgluon_enabler.dylib:/tmp/b.dylib",
        NULL
    };
    char **res_other = env_filter_build("/usr/bin/true", env_other, "libgluon_enabler.dylib");
    assert(res_other != NULL);
    assert(strcmp(res_other[0], "PATH=/usr/bin") == 0);
    assert(strcmp(res_other[1], "DYLD_INSERT_LIBRARIES=/tmp/a.dylib:/tmp/b.dylib") == 0);
    assert(res_other[2] == NULL);
    env_filter_free(res_other);
}

static void test_status_and_config(void) {
    char esc[64];
    enabler_json_escape("a\"b\\c\nd", esc, sizeof(esc));
    assert(strcmp(esc, "a\\\"b\\\\c\\nd") == 0);

    char line[256];
    int n = enabler_format_feature_line(line, sizeof(line), "compat_enable", "ok", "1794536281", "hooked",
                                        "2026-12-06T00:00:00Z");
    assert(n > 0);
    assert(strcmp(line, "{\"source\":\"enabler\",\"event\":\"feature\",\"feature\":\"compat_enable\","
                        "\"state\":\"ok\",\"steam_build\":\"1794536281\",\"detail\":\"hooked\","
                        "\"time\":\"2026-12-06T00:00:00Z\"}\n") == 0);

    char build[32];
    assert(enabler_parse_manifest_build("\"osx\"\n{\n\t\"version\"\t\t\"1794536281\"\n}\n", build, sizeof(build)));
    assert(strcmp(build, "1794536281") == 0);

    char nested_manifest[] =
        "\"osx\"\n{\n"
        "\t\"subpkg\" { \"version\" \"1111111111\" }\n"
        "\t\"version\"\t\t\"1794536281\"\n"
        "}\n";
    assert(enabler_parse_manifest_build(nested_manifest, build, sizeof(build)));
    assert(strcmp(build, "1794536281") == 0);

    EnablerConfig cfg;
    memset(&cfg, 0, sizeof(cfg));
    snprintf(cfg.disable_list, sizeof(cfg.disable_list), "webpatch, terminate_fallback");
    assert(enabler_config_is_disabled(&cfg, "webpatch"));
    assert(enabler_config_is_disabled(&cfg, "terminate_fallback"));
    assert(!enabler_config_is_disabled(&cfg, "compat_enable"));
}

static void put_u32_le(uint8_t *dst, uint32_t v) {
    dst[0] = (uint8_t)(v & 0xffu);
    dst[1] = (uint8_t)((v >> 8) & 0xffu);
    dst[2] = (uint8_t)((v >> 16) & 0xffu);
    dst[3] = (uint8_t)((v >> 24) & 0xffu);
}

static void test_review_hardening(void) {
    assert(compat_proto_replacement_body_alloc_size(41) == 45);
    assert(compat_proto_replacement_body_alloc_size(0) == 4);

    /* 1. ADRP x0, 0x101000 -> MOVZ x0, #1 -> ADD x0, x0, #0x20: must NOT match 0x101020. */
    uint8_t clobber_text[16];
    put_u32_le(clobber_text + 0, 0x90000080u);  /* adrp x0, +0x10000 (from 0x1000 -> 0x11000) */
    put_u32_le(clobber_text + 4, 0x52800020u);  /* mov w0, #1 (clobbers x0!) */
    put_u32_le(clobber_text + 8, 0x91008000u);  /* add x0, x0, #0x20 */
    put_u32_le(clobber_text + 12, 0xd65f03c0u); /* ret */
    uint64_t pcs[2];
    assert(macho_find_adrp_add_xrefs(clobber_text, sizeof(clobber_text), 0x1000, 0x11020, pcs, 2) == 0);

    /* 2. Mid-function `sub sp, sp, #0x10` without nearby `stp` must be skipped in favor of real prologue. */
    uint8_t pro_text[24];
    put_u32_le(pro_text + 0, 0xd10083ffu);  /* sub sp, sp, #0x20 (real prologue) */
    put_u32_le(pro_text + 4, 0xa9017bfdu);  /* stp x29, x30, [sp, #0x10] */
    put_u32_le(pro_text + 8, 0xd10043ffu);  /* sub sp, sp, #0x10 (mid-function, no stp after) */
    put_u32_le(pro_text + 12, 0x52800020u); /* mov w0, #1 */
    put_u32_le(pro_text + 16, 0x910003e0u); /* mov x0, sp */
    put_u32_le(pro_text + 20, 0xd65f03c0u); /* ret */
    assert(macho_find_prologue_back(pro_text, sizeof(pro_text), 0x2000, 0x2010, 64) == 0x2000);

    /* 3. > 8 KB anchor JSON loading and validated flag. */
    char tmp_dir[] = "/tmp/gluon-anchor-test.XXXXXX";
    assert(mkdtemp(tmp_dir) != NULL);
    char anchor_path[256];
    snprintf(anchor_path, sizeof(anchor_path), "%s/99990001.json", tmp_dir);
    FILE *f = fopen(anchor_path, "w");
    assert(f != NULL);
    fprintf(f, "{\"schema_version\":1,\"steam_build\":\"99990001\",\"padding\":\"");
    for (int i = 0; i < 10000; i++) fputc('a', f);
    fprintf(f, "\",\"anchors\":{\"compat_enable\":{\"string\":\"CustomAnchor\",\"flag_offset_hint\":2064}}}\n");
    fclose(f);

    AnchorDB db;
    bool used_fallback = true;
    anchor_db_load(tmp_dir, "99990001", &db, &used_fallback);
    assert(!used_fallback);
    assert(db.validated);
    assert(strcmp(db.compat_enable_str, "CustomAnchor") == 0);

    anchor_db_load(tmp_dir, "99999999", &db, &used_fallback);
    assert(used_fallback);
    assert(!db.validated);

    unlink(anchor_path);
    rmdir(tmp_dir);

    /* 4. Cold-start steam:// URL must still enable the inner Steam.AppBundle steam_osx,
     * while outer steam_osx with steam:// or -shutdown is ignored. */
    char *url_argv[] = {"steam_osx", "steam://rungameid/275390", NULL};
    char *shutdown_argv[] = {"steam_osx", "-shutdown", NULL};
    char *plain_argv[] = {"steam_osx", NULL};
    char *helper_argv[] = {"Steam Helper", NULL};
    char *renderer_argv[] = {"Steam Helper", "--type=renderer", NULL};
    assert(enabler_classify_process(
               "/Users/u/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steam_osx",
               2, url_argv) == ROLE_STEAM_OSX);
    assert(enabler_classify_process("/Applications/Steam.app/Contents/MacOS/steam_osx", 2, url_argv) == ROLE_IGNORE);
    assert(enabler_classify_process("/Applications/Steam.app/Contents/MacOS/steam_osx", 2, shutdown_argv) == ROLE_IGNORE);
    assert(enabler_classify_process(
               "/Users/u/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steam_osx",
               2, shutdown_argv) == ROLE_IGNORE);
    assert(enabler_classify_process("/Applications/Steam.app/Contents/MacOS/steam_osx", 1, plain_argv) == ROLE_STEAM_LAUNCHER);
    assert(enabler_classify_process("/tmp/Steam Helper", 1, helper_argv) == ROLE_STEAM_HELPER);
    assert(enabler_classify_process("/tmp/Steam Helper", 2, renderer_argv) == ROLE_IGNORE);

    /* 5. terminate_is_safe_process_chain: never Steam binaries or generic /gluon or wine substrings. */
    const char *rt_dir = "/Users/u/projects/gluon/dist/gluon";
    const char *steam_helper_chain[] = {
        "/Users/u/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/Steam Helper",
        "/Users/u/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steam_osx"
    };
    assert(!terminate_is_safe_process_chain(steam_helper_chain, 2, rt_dir));

    const char *dev_shell_chain[] = {
        "/Users/u/projects/gluon/wine-test/bin/wine",
        "/bin/zsh"
    };
    assert(!terminate_is_safe_process_chain(dev_shell_chain, 2, rt_dir));

    const char *game_chain[] = {
        "/Users/u/Library/Application Support/Steam/steamapps/common/Guacamelee/game.exe",
        "/Users/u/projects/gluon/dist/gluon/gluon",
        "/Users/u/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steam_osx"
    };
    assert(terminate_is_safe_process_chain(game_chain, 3, rt_dir));

    const char *wineserver_chain[] = {
        "/Users/u/projects/gluon/dist/gluon/bin/wineserver",
        "/Users/u/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steam_osx"
    };
    assert(terminate_is_safe_process_chain(wineserver_chain, 2, rt_dir));

    const char *unrelated_chain[] = {"/usr/bin/open", "/sbin/launchd"};
    assert(!terminate_is_safe_process_chain(unrelated_chain, 2, rt_dir));
}

int main(void) {
    test_macho_scan();
    test_anchor_db();
    test_compat_proto();
    test_webpatch();
    test_env_filter();
    test_status_and_config();
    test_review_hardening();
    printf("enabler unit tests: all passed\n");
    return 0;
}
