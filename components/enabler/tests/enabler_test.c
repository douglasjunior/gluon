#include "core/enabler_config.h"
#include "core/enabler_io.h"
#include "core/enabler_process.h"
#include "core/enabler_status.h"
#include "features/compat_proto.h"
#include "features/env_filter.h"
#include "features/terminate_policy.h"
#include "features/webpatch_rules.h"
#include "features/webpatch_verify.h"
#include "locator/anchor_db.h"
#include "locator/macho_scan.h"
#include "locator/steamclient_locate.h"
#include "tests/fixtures/arm64_snippets.h"

#include <assert.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static void put_u32_le(uint8_t *dst, uint32_t v) {
    dst[0] = (uint8_t)(v & 0xffu);
    dst[1] = (uint8_t)((v >> 8) & 0xffu);
    dst[2] = (uint8_t)((v >> 16) & 0xffu);
    dst[3] = (uint8_t)((v >> 24) & 0xffu);
}

static void encode_insns(const uint32_t *insns, size_t count, uint8_t *out) {
    for (size_t i = 0; i < count; i++) put_u32_le(out + i * 4, insns[i]);
}

static uint32_t insn_adrp(uint8_t rd, uint64_t pc, uint64_t target_page) {
    int64_t delta = ((int64_t)target_page - (int64_t)(pc & ~0xfffULL)) >> 12;
    uint32_t imm = (uint32_t)delta & 0x1fffffu;
    return 0x90000000u | ((imm & 0x3u) << 29) | (((imm >> 2) & 0x7ffffu) << 5) | (rd & 31u);
}

static uint32_t insn_add_imm(uint8_t rd, uint8_t rn, uint32_t imm12) {
    return 0x91000000u | ((imm12 & 0xfffu) << 10) | ((rn & 31u) << 5) | (rd & 31u);
}

static uint32_t insn_bl(uint64_t pc, uint64_t target) {
    int64_t off = ((int64_t)target - (int64_t)pc) >> 2;
    return 0x94000000u | ((uint32_t)off & 0x03ffffffu);
}

static uint32_t insn_b(uint64_t pc, uint64_t target) {
    int64_t off = ((int64_t)target - (int64_t)pc) >> 2;
    return 0x14000000u | ((uint32_t)off & 0x03ffffffu);
}

static void test_macho_scan(void) {
    const uint8_t cstrings[] = "hello\0CCompatManager::BIsCompatibilityToolEnabled\0tail\0";
    assert(macho_find_cstring(cstrings, sizeof(cstrings) - 1, 0x20000, "BIsCompatibilityToolEnabled") == 0);
    assert(macho_find_cstring(cstrings, sizeof(cstrings) - 1, 0x20000,
                              "CCompatManager::BIsCompatibilityToolEnabled") == 0x20006);

    uint8_t text_buf[sizeof(k_arm64_test_insns)];
    encode_insns(k_arm64_test_insns, sizeof(k_arm64_test_insns) / 4, text_buf);

    uint64_t pcs[4];
    assert(macho_find_adrp_add_xrefs(text_buf, sizeof(text_buf), 0x10000, 0x20010, pcs, 4) == 1);
    assert(pcs[0] == 0x1000c);
    assert(macho_find_prologue_back(text_buf, sizeof(text_buf), 0x10000, pcs[0], 64) == 0x10000);

    uint8_t rt = 0, rn = 0;
    uint32_t imm = 0;
    assert(macho_decode_ldrb_imm(k_arm64_test_insns[4], &rt, &rn, &imm));
    assert(rt == 8 && rn == 19 && imm == 0x810);

    uint64_t target = 0;
    assert(macho_decode_bl(k_arm64_test_insns[5], 0x10014, &target) && target == 0x10020);
    assert(macho_decode_mov_imm16(k_arm64_test_insns[6], &rt, &imm) && rt == 8 && imm == 2000);
    assert(macho_decode_b(k_arm64_test_insns[7], 0x10018 + 4, &target) && target == 0x10024);

    const uint8_t pat[] = {0x08, 0xfa, 0x80, 0x52};
    const uint8_t mask[] = {0xff, 0xff, 0xff, 0xff};
    assert(macho_find_pattern(text_buf, sizeof(text_buf), pat, mask, 4) == 6 * 4);
}

static void test_adrp_clobber_and_prologue(void) {
    /* ADRP x0, 0x101000 -> MOVZ w0, #1 -> ADD x0, x0, #0x20 must NOT match 0x101020. */
    uint32_t clobber[4] = {0x90000080u, 0x52800020u, 0x91008000u, 0xd65f03c0u};
    uint8_t clobber_text[sizeof(clobber)];
    encode_insns(clobber, 4, clobber_text);
    uint64_t pcs[2];
    assert(macho_find_adrp_add_xrefs(clobber_text, sizeof(clobber_text), 0x1000, 0x11020, pcs, 2) == 0);

    /* Mid-function `sub sp, sp, #0x10` without nearby `stp` must be skipped in favor of real prologue. */
    uint32_t pro[6] = {0xd10083ffu, 0xa9017bfdu, 0xd10043ffu, 0x52800020u, 0x910003e0u, 0xd65f03c0u};
    uint8_t pro_text[sizeof(pro)];
    encode_insns(pro, 6, pro_text);
    assert(macho_find_prologue_back(pro_text, sizeof(pro_text), 0x2000, 0x2010, 64) == 0x2000);
}

static void assert_missing_key_fails(const char *base_json, const char *key_to_remove) {
    char *copy = strdup(base_json);
    assert(copy != NULL);
    char pattern[128];
    snprintf(pattern, sizeof(pattern), "\"%s\":", key_to_remove);
    char *hit = strstr(copy, pattern);
    assert(hit != NULL);
    /* Replace the key name with an unknown key so the JSON stays syntactically valid. */
    memcpy(hit + 1, "x", 1);

    AnchorDB bad;
    char err[192];
    assert(!anchor_db_parse_json(copy, &bad, err, sizeof(err)));
    assert(strstr(err, key_to_remove) != NULL);
    free(copy);
}

static void test_anchor_db(void) {
    char *json = enabler_read_file_bounded("components/enabler/anchors/1794536281.json", 1024 * 1024, NULL);
    assert(json != NULL);
    AnchorDB db;
    char err[192];
    assert(anchor_db_parse_json(json, &db, err, sizeof(err)));

    assert(db.schema_version == 2);
    assert(strcmp(db.steam_build, "1794536281") == 0);
    assert(strcmp(db.compat_enable.string, "CCompatManager::BIsCompatibilityToolEnabled") == 0);
    assert(db.compat_enable.flag_offset == 2064);
    assert(db.compat_webui.tools_vec_offset == 800);
    assert(db.compat_webui.mappings_map_offset == 1016);
    assert(db.compat_webui.reply_msg_type == 147);
    assert(db.compat_webui.unverified_layout.hdr_flags_mask == 96);
    assert(db.terminate_fallback.kill_timeout_ms == 2000);
    assert(db.webpatch_anchor_count == 3);
    assert(db.webpatch_gate_scan_back == 160);
    assert(strcmp(db.webpatch_replacement, "(!0)") == 0);

    /* Reject schema v1, incomplete JSON, unsupported arch, and any missing required key (including zero-valued ones). */
    AnchorDB bad;
    assert(!anchor_db_parse_json("{\"schema_version\":1,\"steam_build\":\"1794536281\"}", &bad, err, sizeof(err)));
    assert(!anchor_db_parse_json("{\"schema_version\":2,\"steam_build\":\"1794536281\"}", &bad, err, sizeof(err)));
    assert_missing_key_fails(json, "msg_body_vec_offset");
    assert_missing_key_fails(json, "hdr_flags_mask");
    assert_missing_key_fails(json, "vtable_dtor_slot");
    assert_missing_key_fails(json, "tools_vec_elems_offset");
    assert_missing_key_fails(json, "specify_priority");
    assert_missing_key_fails(json, "cpp_string_sso_flag_offset");
    assert_missing_key_fails(json, "replacement");

    char *bad_arch = strdup(json);
    assert(bad_arch != NULL);
    char *arch_hit = strstr(bad_arch, "\"arch\": \"arm64\"");
    assert(arch_hit != NULL);
    memcpy(arch_hit, "\"arch\": \"amd64\"", 15);
    assert(!anchor_db_parse_json(bad_arch, &bad, err, sizeof(err)));
    assert(strcmp(err, "unsupported value for 'arch'") == 0);
    free(bad_arch);

    /* First-error-wins: multiple errors in JSON report the first error encountered. */
    assert(!anchor_db_parse_json("{\"schema_version\":1,\"steam_build\":\"\"}", &bad, err, sizeof(err)));
    assert(strcmp(err, "invalid value for 'schema_version'") == 0);

    /* Item 7: invalid values must preserve "invalid value for '<full_key>'" (not "malformed object"). */
    char *bad_val = strdup(json);
    assert(bad_val != NULL);
    char *flag_hit = strstr(bad_val, "\"flag_offset\": 2064");
    assert(flag_hit != NULL);
    memcpy(flag_hit, "\"flag_offset\":    0", 19);
    assert(!anchor_db_parse_json(bad_val, &bad, err, sizeof(err)));
    assert(strcmp(err, "invalid value for 'anchors.compat_enable.flag_offset'") == 0);
    free(bad_val);

    char *bad_syntax = strdup(json);
    assert(bad_syntax != NULL);
    char *ce_hit = strstr(bad_syntax, "\"compat_enable\": {");
    assert(ce_hit != NULL);
    char *brace_hit = strchr(ce_hit, '{');
    assert(brace_hit != NULL);
    brace_hit[1] = ':';
    assert(!anchor_db_parse_json(bad_syntax, &bad, err, sizeof(err)));
    assert(strcmp(err, "malformed object 'anchors.compat_enable'") == 0);
    /* Anchor DB enforces WEBPATCH_ANCHOR_MAX (8) instead of silently truncating. */
    char *nine_json = strdup(json);
    assert(nine_json != NULL);
    const char *wp_needle = "\"#Settings_SteamPlay_SteamPlay\"";
    char *wp_hit = strstr(nine_json, wp_needle);
    assert(wp_hit != NULL);
    size_t head_len = (size_t)(wp_hit - nine_json) + strlen(wp_needle);
    size_t nine_cap = strlen(nine_json) + 256;
    char *expanded = (char *)malloc(nine_cap);
    assert(expanded != NULL);
    memcpy(expanded, nine_json, head_len);
    snprintf(expanded + head_len, nine_cap - head_len,
             ",\"#A4\",\"#A5\",\"#A6\",\"#A7\",\"#A8\",\"#A9\"%s", nine_json + head_len);
    assert(!anchor_db_parse_json(expanded, &bad, err, sizeof(err)));
    assert(strstr(err, "webpatch.anchors") != NULL);
    free(expanded);
    free(nine_json);

    free(bad_syntax);
    free(json);

    AnchorDB fb;
    assert(!anchor_db_load("/nonexistent/anchors", "9999999999", &fb, err, sizeof(err)));
    assert(!fb.validated);
}

static void test_large_anchor_json(void) {
    char *base_json = enabler_read_file_bounded("components/enabler/anchors/1794536281.json", 1024 * 1024, NULL);
    assert(base_json != NULL);
    char *brace = strchr(base_json, '{');
    assert(brace != NULL);

    char tmp_dir[] = "build/gluon-anchor-test.XXXXXX";
    assert(mkdtemp(tmp_dir) != NULL);
    char anchor_path[256];
    snprintf(anchor_path, sizeof(anchor_path), "%s/1794536281.json", tmp_dir);
    FILE *f = fopen(anchor_path, "w");
    assert(f != NULL);
    fprintf(f, "{\"padding\":\"");
    for (int i = 0; i < 10000; i++) fputc('a', f);
    fprintf(f, "\",%s\n", brace + 1);
    fclose(f);
    free(base_json);

    AnchorDB db;
    char err[192];
    assert(anchor_db_load(tmp_dir, "1794536281", &db, err, sizeof(err)));
    assert(db.validated);
    assert(db.compat_enable.flag_offset == 2064);

    assert(!anchor_db_load(tmp_dir, "99999999", &db, err, sizeof(err)));
    assert(!db.validated);

    unlink(anchor_path);
    rmdir(tmp_dir);
}

static void test_steamclient_locators(void) {
    char *json = enabler_read_file_bounded("components/enabler/anchors/1794536281.json", 1024 * 1024, NULL);
    assert(json != NULL);
    AnchorDB db;
    char err[192];
    assert(anchor_db_parse_json(json, &db, err, sizeof(err)));
    free(json);

    /* Build synthetic __cstring section at 0x20000 and __text section at 0x10000. */
    uint8_t cstr[1024];
    memset(cstr, 0, sizeof(cstr));
    size_t coff = 1;
    const char *strs[] = {
        db.compat_enable.string,            /* 0 */
        db.oslist_override.string,          /* 1 */
        db.compat_webui.dispatch_string,    /* 2 */
        db.compat_webui.recvpkt_string,     /* 3 */
        db.compat_webui.broadcast_string,   /* 4 */
        db.compat_webui.specify_string,     /* 5 */
        db.compat_webui.async_send_string,  /* 6 */
        db.compat_webui.serialize_body_string, /* 7 */
        db.compat_webui.tools_vec_string,   /* 8 */
        db.compat_webui.mappings_map_string,/* 9 */
        db.terminate_fallback.string,       /* 10 */
    };
    uint64_t svm[11];
    for (size_t i = 0; i < 11; i++) {
        svm[i] = 0x20000 + coff;
        size_t slen = strlen(strs[i]) + 1;
        memcpy(cstr + coff, strs[i], slen);
        coff += slen;
    }

    uint32_t code[512];
    for (size_t i = 0; i < 512; i++) code[i] = 0xd503201fu; /* nop */
    const uint64_t base = 0x10000;
    size_t idx = 0;

    /* 1. CCompatManager ctor at 0x10000 (idx 0): bl + cmp w0,#0 + cset w8,eq + strb w8,[x19,#0x810] */
    code[idx++] = 0xd10103ffu; /* sub sp, sp, #0x40 */
    code[idx++] = 0xa9014ff4u; /* stp x20, x19, [sp, #0x10] */
    code[idx++] = 0x94000001u; /* bl +4 */
    code[idx++] = 0x7100001fu; /* cmp w0, #0 */
    uint64_t expected_cset_vm = base + idx * 4;
    code[idx++] = 0x1a9f17e8u; /* cset w8, eq */
    code[idx++] = 0x39204268u; /* strb w8, [x19, #0x810] */
    code[idx++] = 0xd65f03c0u; /* ret */

    /* Helper target stubs at idx 10..15 */
    uint64_t stub_fn = base + 12 * 4;
    code[12] = 0xd10083ffu;
    code[13] = 0xa9017bfdu;
    code[14] = 0xd65f03c0u;
    idx = 20;

    /* 2. GetOSListOverrideForApp at idx 20 (0x10050) */
    uint64_t oslist_vm = base + idx * 4;
    code[idx++] = 0xd10103ffu;
    code[idx++] = 0xa9014ff4u;
    code[idx] = insn_adrp(0, base + idx * 4, svm[1]); idx++;
    code[idx] = insn_add_imm(0, 0, (uint32_t)(svm[1] & 0xfff)); idx++;
    code[idx++] = 0xd65f03c0u;

    /* 3. BIsCompatibilityToolEnabled at idx 30 (0x10078) */
    uint64_t compat_enable_vm = base + idx * 4;
    code[idx++] = 0xd10103ffu;
    code[idx++] = 0xa9014ff4u;
    code[idx] = insn_adrp(0, base + idx * 4, svm[0]); idx++;
    code[idx] = insn_add_imm(0, 0, (uint32_t)(svm[0] & 0xfff)); idx++;
    code[idx++] = 0x39604268u; /* ldrb w8, [x19, #0x810] */
    code[idx] = insn_bl(base + idx * 4, oslist_vm); idx++;
    code[idx++] = 0xd65f03c0u;

    /* 4. BDispatchMessage at idx 50 */
    uint64_t dispatch_vm = base + idx * 4;
    code[idx++] = 0xd10103ffu;
    code[idx++] = 0xa9014ff4u;
    code[idx] = insn_adrp(0, base + idx * 4, svm[2]); idx++;
    code[idx] = insn_add_imm(0, 0, (uint32_t)(svm[2] & 0xfff)); idx++;
    for (int k = 0; k < 4; k++) {
        code[idx++] = insn_add_imm(0, 31, 0x20);
        code[idx] = insn_bl(base + idx * 4, stub_fn + k * 4); idx++;
    }
    code[idx++] = 0x52801261u; /* mov w1, #147 */
    code[idx] = insn_bl(base + idx * 4, stub_fn); idx++;
    code[idx++] = 0x52800c00u; /* mov w0, #96 */
    code[idx] = insn_bl(base + idx * 4, stub_fn); idx++;
    code[idx++] = 0xd65f03c0u;

    /* 5. RecvPkt, Broadcast, Specify, AsyncSend */
    uint64_t recvpkt_vm = base + idx * 4;
    code[idx++] = 0xd10103ffu; code[idx++] = 0xa9014ff4u;
    code[idx] = insn_adrp(0, base + idx * 4, svm[3]); idx++;
    code[idx] = insn_add_imm(0, 0, (uint32_t)(svm[3] & 0xfff)); idx++;
    code[idx++] = 0xd65f03c0u;

    uint64_t broadcast_vm = base + idx * 4;
    code[idx++] = 0xd10103ffu; code[idx++] = 0xa9014ff4u;
    code[idx] = insn_adrp(0, base + idx * 4, svm[4]); idx++;
    code[idx] = insn_add_imm(0, 0, (uint32_t)(svm[4] & 0xfff)); idx++;
    code[idx++] = 0xd65f03c0u;

    uint64_t specify_vm = base + idx * 4;
    code[idx++] = 0xd10103ffu; code[idx++] = 0xa9014ff4u;
    code[idx] = insn_adrp(0, base + idx * 4, svm[5]); idx++;
    code[idx] = insn_add_imm(0, 0, (uint32_t)(svm[5] & 0xfff)); idx++;
    code[idx++] = 0xd65f03c0u;

    uint64_t async_send_vm = base + idx * 4;
    code[idx++] = 0xd10103ffu; code[idx++] = 0xa9014ff4u;
    code[idx] = insn_adrp(0, base + idx * 4, svm[6]); idx++;
    code[idx] = insn_add_imm(0, 0, (uint32_t)(svm[6] & 0xfff)); idx++;
    code[idx++] = 0xd65f03c0u;

    /* 6. SerializeBody (add x0, x19, #0x50 -> bl) + Validate field offsets */
    code[idx++] = 0xd10103ffu; code[idx++] = 0xa9014ff4u;
    code[idx++] = insn_add_imm(0, 19, 0x50);
    code[idx] = insn_bl(base + idx * 4, stub_fn); idx++;
    code[idx] = insn_adrp(0, base + idx * 4, svm[7]); idx++;
    code[idx] = insn_add_imm(0, 0, (uint32_t)(svm[7] & 0xfff)); idx++;
    code[idx] = insn_adrp(0, base + idx * 4, svm[8]); idx++;
    code[idx] = insn_add_imm(0, 0, (uint32_t)(svm[8] & 0xfff)); idx++;
    code[idx++] = insn_add_imm(0, 19, 800);
    code[idx] = insn_adrp(0, base + idx * 4, svm[9]); idx++;
    code[idx] = insn_add_imm(0, 0, (uint32_t)(svm[9] & 0xfff)); idx++;
    code[idx++] = insn_add_imm(0, 19, 1016);
    code[idx++] = 0xd65f03c0u;

    /* 7. Terminate: step_func -> bl action_fn -> mov w8,#2000 -> b term_fn */
    uint64_t term_vm = base + (idx + 20) * 4;
    uint64_t action_vm = base + (idx + 10) * 4;
    code[idx++] = 0xd10103ffu; code[idx++] = 0xa9014ff4u;
    code[idx] = insn_adrp(0, base + idx * 4, svm[10]); idx++;
    code[idx] = insn_add_imm(0, 0, (uint32_t)(svm[10] & 0xfff)); idx++;
    code[idx] = insn_bl(base + idx * 4, action_vm); idx++;
    code[idx++] = 0xd65f03c0u;

    idx = (size_t)((action_vm - base) / 4);
    code[idx++] = 0x5280fa08u; /* mov w8, #2000 */
    code[idx] = insn_b(base + idx * 4, term_vm); idx++;
    code[idx++] = 0xd65f03c0u;

    idx = (size_t)((term_vm - base) / 4);
    code[idx++] = 0xd10103ffu; code[idx++] = 0xa9014ff4u;
    code[idx++] = 0xd65f03c0u;

    uint8_t text_buf[sizeof(code)];
    encode_insns(code, sizeof(code) / 4, text_buf);
    MachoImage sc = {
        .text = text_buf, .text_size = sizeof(text_buf), .text_vmaddr = base,
        .cstring = cstr, .cstring_size = sizeof(cstr), .cstring_vmaddr = 0x20000,
        .slide = 0,
    };

    SteamclientCtx ctx;
    steamclient_locate_all(&sc, &db, &ctx);
    assert(ctx.compat_enable.ok);
    assert(ctx.compat_enable.func_vm == compat_enable_vm);
    assert(ctx.compat_enable.flag_offset == 2064);
    assert(ctx.compat_enable.ctor_cset_vm == expected_cset_vm);
    assert(ctx.compat_enable.ctor_cset_reg == 8);

    assert(ctx.oslist_override.ok);
    assert(ctx.oslist_override.func_vm == oslist_vm);

    assert(ctx.compat_webui.ok);
    assert(ctx.compat_webui.dispatch_vm == dispatch_vm);
    assert(ctx.compat_webui.recvpkt_vm == recvpkt_vm);
    assert(ctx.compat_webui.broadcast_vm == broadcast_vm);
    assert(ctx.compat_webui.specify_vm == specify_vm);
    assert(ctx.compat_webui.async_send_vm == async_send_vm);
    assert(ctx.compat_webui.tools_vec_offset == 800);
    assert(ctx.compat_webui.mappings_map_offset == 1016);
    assert(ctx.compat_webui.msg_body_vec_offset == 80);
    assert(ctx.compat_webui.reply_msg_type == 147);
    assert(ctx.compat_webui.reply_alloc_size == 96);

    assert(ctx.terminate.ok);
    assert(ctx.terminate.func_vm == term_vm);

    /* Negative checks: wrong flag offset, missing caller, wrong kill timeout. */
    AnchorDB bad_db = db;
    bad_db.compat_enable.flag_offset = 0x999;
    CompatEnableLoc bad_ce;
    assert(!steamclient_locate_compat_enable(&sc, &bad_db.compat_enable, &bad_ce));
    assert(strcmp(bad_ce.fail_reason, "flag offset mismatch") == 0);

    OslistOverrideLoc bad_os;
    assert(!steamclient_locate_oslist_override(&sc, &db.oslist_override, 0, &bad_os));
    assert(strcmp(bad_os.fail_reason, "caller check failed") == 0);

    bad_db.terminate_fallback.kill_timeout_ms = 5000;
    TerminateLoc bad_tf;
    assert(!steamclient_locate_terminate(&sc, &bad_db.terminate_fallback, &bad_tf));
}

static void test_compat_proto(void) {
    const uint8_t get_req[] = {0x08, 0x88, 0xf7, 0x19};
    uint32_t appid = 0;
    assert(compat_proto_decode_get_tools_req(get_req, sizeof(get_req), &appid));
    assert(appid == 424840);

    const uint8_t spec_req[] = {
        0x08, 0xbe, 0xe9, 0x11,
        0x12, 0x0c, 'g','l','u','o','n','_','p','r','o','t','o','n'
    };
    char tool[64];
    assert(compat_proto_decode_specify_req(spec_req, sizeof(spec_req), &appid, tool, sizeof(tool)));
    assert(appid == 292030);
    assert(strcmp(tool, "gluon_proton") == 0);

    CompatToolEntry tools[1] = {{
        .name = "gluon_proton", .display_name = "Gluon",
        .is_default = true, .is_active = true, .is_legacy = false, .is_incompatible = false
    }};
    uint8_t resp[256];
    int rlen = compat_proto_encode_get_tools_resp(resp, sizeof(resp), tools, 1, "gluon_proton", "gluon_proton");
    assert(rlen > 0);
    assert(memmem(resp, (size_t)rlen, "gluon_proton", 12) != NULL);
    assert(memmem(resp, (size_t)rlen, "Gluon", 5) != NULL);
    assert(compat_proto_replacement_body_alloc_size(41) == 45);
    assert(compat_proto_replacement_body_alloc_size(0) == 4);
}

static void test_webpatch(void) {
    assert(webpatch_is_target_js_path("/Users/u/Steam/steamui/sp.js"));
    assert(webpatch_is_target_js_path("/Users/u/Steam/steamui/chunk-123.js"));
    assert(!webpatch_is_target_js_path("/Users/u/Steam/steamui/sp.css"));
    assert(!webpatch_is_target_js_path("/Users/u/other/sp.js"));

    char *json = enabler_read_file_bounded("components/enabler/anchors/1794536281.json", 1024 * 1024, NULL);
    assert(json != NULL);
    AnchorDB db;
    char err[192];
    assert(anchor_db_parse_json(json, &db, err, sizeof(err)));
    free(json);

    assert(webpatch_required_anchor_count(NULL) == 0);
    assert(webpatch_required_anchor_count(&db) == 3);

    size_t len = 0;
    char *fixture = enabler_read_file_bounded("components/enabler/tests/fixtures/sp_compat_snippet.js", 1024 * 1024,
                                              &len);
    assert(fixture != NULL);
    char *out = NULL;
    size_t out_len = 0;
    WebpatchStats stats;
    /* Without a validated anchor DB, webpatch_apply must refuse to patch. */
    assert(!webpatch_apply(fixture, len, NULL, &out, &out_len, &stats));
    assert(out == NULL && stats.patches_applied == 0);

    assert(webpatch_apply(fixture, len, &db, &out, &out_len, &stats));
    assert(stats.anchors_matched == 3);
    assert(stats.patches_applied == 4);
    assert(stats.anchors_found_mask == 7U);
    assert(stats.anchors_patched_mask == 7U);
    assert(strstr(out, "(0,h.CI)()") == NULL);
    assert(strstr(out, "(0,C.CI)()") == NULL);
    assert(strstr(out, "(!0)&&Rr.push") != NULL);
    assert(strstr(out, "visible:gr&&(!0)") != NULL);
    assert(strstr(out, "return(!0)?") != NULL);
    free(out);

    /* Dry-run probe (out_buf == NULL) computes stats without allocating output. */
    WebpatchStats dry_stats;
    assert(webpatch_apply(fixture, len, &db, NULL, NULL, &dry_stats));
    assert(dry_stats.anchors_matched == 3);
    assert(dry_stats.patches_applied == 4);
    assert(dry_stats.anchors_patched_mask == 7U);
    free(fixture);

    /* Partial match: only 1 of 3 anchors has a gate; another anchor (>160B away) has no gate. */
    char partial_js[512];
    memset(partial_js, 'x', sizeof(partial_js));
    const char *p1 = "a&&(0,m.fn)()&&\"#AppProperties_CompatibilityPage\";";
    const char *p2 = "\"#Settings_Page_Compatibility\";";
    memcpy(partial_js, p1, strlen(p1));
    memcpy(partial_js + 300, p2, strlen(p2) + 1);
    WebpatchStats pstats;
    assert(webpatch_apply(partial_js, 300 + strlen(p2), &db, &out, &out_len, &pstats));
    assert(pstats.anchors_matched == 2);
    assert(pstats.anchors_found_mask == 3U);
    assert(pstats.anchors_patched_mask == 1U);
    free(out);

    const char *unrelated = "console.log('hello steam');";
    assert(!webpatch_apply(unrelated, strlen(unrelated), &db, &out, &out_len, &stats));
    assert(stats.patches_applied == 0);
    assert(stats.anchors_patched_mask == 0U);
    assert(out == NULL);

    /* Non-starvation: 40 gated matches of anchor 0 must not starve anchors 1 and 2 out of spans/mask. */
    char many_js[8192];
    size_t mpos = 0;
    for (int i = 0; i < 40; i++) {
        int wn = snprintf(many_js + mpos, sizeof(many_js) - mpos,
                          "(0,m.fn)()&&\"#AppProperties_CompatibilityPage\";");
        assert(wn > 0);
        mpos += (size_t)wn;
    }
    int w2 = snprintf(many_js + mpos, sizeof(many_js) - mpos,
                      "(0,m.fn)()&&\"#Settings_Page_Compatibility\";"
                      "(0,m.fn)()&&\"#Settings_SteamPlay_SteamPlay\";");
    assert(w2 > 0);
    mpos += (size_t)w2;
    assert(webpatch_apply(many_js, mpos, &db, &out, &out_len, &stats));
    assert(stats.patches_applied == 42);
    assert(stats.anchors_patched_mask == 7U);
    assert(strstr(out, "(0,m.fn)()") == NULL);
    free(out);

    /* Invalid anchor count (> WEBPATCH_ANCHOR_MAX) must fail with zeroed stats. */
    AnchorDB bad_wp_db;
    memset(&bad_wp_db, 0, sizeof(bad_wp_db));
    bad_wp_db.webpatch_anchor_count = WEBPATCH_ANCHOR_MAX + 1;
    stats.anchors_patched_mask = 0xffU;
    stats.patches_applied = 99;
    assert(!webpatch_apply(many_js, mpos, &bad_wp_db, &out, &out_len, &stats));
    assert(stats.anchors_patched_mask == 0U && stats.patches_applied == 0);
}

static void test_env_filter(void) {
    char *env1[] = {"PATH=/usr/bin", "DYLD_INSERT_LIBRARIES=/tmp/libgluon_enabler.dylib", NULL};
    assert(env_filter_build("/Applications/Steam.app/Contents/MacOS/steam_osx", env1, "libgluon_enabler.dylib") == NULL);
    assert(env_filter_build("/tmp/Steam Helper", env1, "libgluon_enabler.dylib") == NULL);

    char *env_compat[] = {
        "PATH=/usr/bin", "STEAM_COMPAT_DATA_PATH=/tmp/pfx",
        "DYLD_INSERT_LIBRARIES=/tmp/gameoverlayrenderer.dylib:/tmp/libgluon_enabler.dylib",
        "STEAM_DYLD_INSERT_LIBRARIES=/tmp/libgluon_enabler.dylib:/tmp/libgluon_overlay_glfix.dylib",
        "DYLD_INSERT_LIBRARIES=/tmp/libgluon_enabler.dylib", NULL
    };
    char **res_compat = env_filter_build("/tmp/gluon", env_compat, "libgluon_enabler.dylib");
    assert(res_compat != NULL);
    assert(strcmp(res_compat[2], "DYLD_INSERT_LIBRARIES=/tmp/gameoverlayrenderer.dylib") == 0);
    assert(strcmp(res_compat[3], "STEAM_DYLD_INSERT_LIBRARIES=/tmp/libgluon_overlay_glfix.dylib") == 0);
    assert(res_compat[4] == NULL);
    env_filter_free(res_compat);

    char *env_single[] = {"PATH=/usr/bin", "DYLD_INSERT_LIBRARIES=/tmp/libgluon_enabler.dylib", NULL};
    char **res_single = env_filter_build("/usr/bin/true", env_single, "libgluon_enabler.dylib");
    assert(res_single != NULL && res_single[1] == NULL);
    env_filter_free(res_single);

    char *env_other[] = {"PATH=/usr/bin", "DYLD_INSERT_LIBRARIES=/tmp/a.dylib:/tmp/libgluon_enabler.dylib:/tmp/b.dylib", NULL};
    char **res_other = env_filter_build("/usr/bin/true", env_other, "libgluon_enabler.dylib");
    assert(res_other != NULL);
    assert(strcmp(res_other[1], "DYLD_INSERT_LIBRARIES=/tmp/a.dylib:/tmp/b.dylib") == 0);
    env_filter_free(res_other);
}

static void test_status_and_config(void) {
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

    EnablerConfig cfg;
    memset(&cfg, 0, sizeof(cfg));
    snprintf(cfg.disable_list, sizeof(cfg.disable_list), "webpatch, terminate_fallback");
    assert(enabler_config_is_disabled(&cfg, "webpatch"));
    assert(enabler_config_is_disabled(&cfg, "terminate_fallback"));
    assert(!enabler_config_is_disabled(&cfg, "compat_enable"));
}

static void test_process_classification(void) {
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
}

static void test_terminate_policy(void) {
    const char *rt_dir = "/Users/u/projects/gluon/dist/gluon";
    const char *steam_helper_chain[] = {
        "/Users/u/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/Steam Helper",
        "/Users/u/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steam_osx"
    };
    assert(!terminate_is_safe_process_chain(steam_helper_chain, 2, rt_dir));

    const char *dev_shell_chain[] = {"/Users/u/projects/gluon/wine-test/bin/wine", "/bin/zsh"};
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

static void test_dependency_and_io_and_terminate_window(void) {
    /* B3: explicit feature dependency status. */
    bool should_skip = false;
    char detail[96];
    assert(enabler_dependency_status(FEAT_STATE_OK, "compat_enable", &should_skip, detail, sizeof(detail)));
    assert(!enabler_dependency_status(FEAT_STATE_DISABLED, "compat_enable", &should_skip, detail, sizeof(detail)));
    assert(should_skip);
    assert(strstr(detail, "compat_enable disabled") != NULL);
    assert(!enabler_dependency_status(FEAT_STATE_FAILED, "compat_enable", &should_skip, detail, sizeof(detail)));
    assert(!should_skip);
    assert(strstr(detail, "compat_enable failed") != NULL);

    /* B4: enabler_read_fd_bounded reads without closing fd and enforces max_bytes. */
    char tmp_path[] = "build/gluon-fd-test.XXXXXX";
    int fd = mkstemp(tmp_path);
    assert(fd >= 0);
    unlink(tmp_path);
    assert(write(fd, "hello-enabler", 13) == 13);
    lseek(fd, 0, SEEK_SET);
    size_t read_len = 0;
    char *fd_buf = enabler_read_fd_bounded(fd, 64, &read_len);
    assert(fd_buf != NULL && read_len == 13 && strcmp(fd_buf, "hello-enabler") == 0);
    free(fd_buf);
    lseek(fd, 0, SEEK_SET);
    assert(enabler_read_fd_bounded(fd, 8, &read_len) == NULL);
    assert(lseek(fd, 0, SEEK_SET) == 0); /* fd still open */
    close(fd);

    /* B6 / Item 8: b term_vm at +196 is outside action_scan_window=192 and must fail; inside 200 succeeds. */
    uint8_t cstr[64];
    memset(cstr, 0, sizeof(cstr));
    const char *step_str = "m_eCurStep >= k_EStepKillSoft && m_eCurStep <= k_EStepDone";
    memcpy(cstr + 1, step_str, strlen(step_str) + 1);
    uint64_t str_vm = 0x20001;

    uint32_t code[128];
    for (size_t i = 0; i < 128; i++) code[i] = 0xd503201fu; /* nop */
    uint64_t base = 0x10000;
    uint64_t action_vm = base + 10 * 4;
    uint64_t term_vm = base + 80 * 4;
    code[0] = 0xd10103ffu;
    code[1] = 0xa9014ff4u;
    code[2] = insn_adrp(0, base + 8, str_vm);
    code[3] = insn_add_imm(0, 0, (uint32_t)(str_vm & 0xfff));
    code[4] = insn_bl(base + 16, action_vm);
    code[5] = 0xd65f03c0u;

    /* Put mov w8, #2000 at action_vm + 188 (index 10 + 47 = 57) and b term_vm at +196 (index 10 + 49 = 59). */
    code[10 + 47] = 0x5280fa08u;
    code[10 + 49] = insn_b(base + (10 + 49) * 4, term_vm);
    code[80] = 0xd10103ffu;
    code[81] = 0xa9014ff4u;
    code[82] = 0xd65f03c0u;

    uint8_t text_buf[sizeof(code)];
    encode_insns(code, sizeof(code) / 4, text_buf);
    MachoImage sc = {
        .text = text_buf, .text_size = sizeof(text_buf), .text_vmaddr = base,
        .cstring = cstr, .cstring_size = sizeof(cstr), .cstring_vmaddr = 0x20000,
        .slide = 0,
    };
    TerminateAnchor anchor = {
        .prologue_scan_back = 128,
        .step_scan_window = 200,
        .action_scan_window = 192,
        .kill_timeout_ms = 2000,
        .branch_lookahead = 16,
    };
    snprintf(anchor.string, sizeof(anchor.string), "%s", step_str);
    TerminateLoc loc;
    assert(!steamclient_locate_terminate(&sc, &anchor, &loc));
    anchor.action_scan_window = 200;
    assert(steamclient_locate_terminate(&sc, &anchor, &loc));
    assert(loc.ok && loc.func_vm == term_vm);

    /* webpatch tracker: pending -> partial stays pending -> all required -> ok; verify failure. */
    char ui_dir[256];
    assert(webpatch_extract_steamui_dir("/Users/u/Steam/steamui/chunks/sp.js", ui_dir, sizeof(ui_dir)));
    assert(strcmp(ui_dir, "/Users/u/Steam/steamui") == 0);
    assert(!webpatch_extract_steamui_dir("/Users/u/other/sp.js", ui_dir, sizeof(ui_dir)));
    assert(webpatch_is_target_js_path("/Users/u/Steam/steamui/chunks/sp.js"));

    WebpatchTracker wt;
    assert(!webpatch_tracker_init(&wt, 0));
    assert(!webpatch_tracker_init(&wt, WEBPATCH_ANCHOR_MAX + 1));
    assert(webpatch_tracker_init(&wt, 3));
    assert(wt.outcome == WEBPATCH_OUTCOME_PENDING);
    assert(!webpatch_tracker_on_file_patched(&wt, 1U)); /* partial 1/3 stays pending */
    assert(wt.outcome == WEBPATCH_OUTCOME_PENDING);
    assert(!webpatch_tracker_on_verify_complete(&wt, 0U, false)); /* incomplete scan -> stay pending */
    assert(wt.outcome == WEBPATCH_OUTCOME_PENDING);
    assert(!webpatch_tracker_on_verify_complete(&wt, 6U, true)); /* remaining 2/3 exist on disk -> stay pending */
    assert(wt.outcome == WEBPATCH_OUTCOME_PENDING);
    assert(webpatch_tracker_on_file_patched(&wt, 6U)); /* all 3/3 patched -> ok */
    assert(wt.outcome == WEBPATCH_OUTCOME_OK);
    assert(!webpatch_tracker_on_verify_complete(&wt, 0U, true)); /* terminal ok ignores verify */

    WebpatchTracker wt_fail;
    assert(webpatch_tracker_init(&wt_fail, 3));
    assert(!webpatch_tracker_on_file_patched(&wt_fail, 1U));
    assert(webpatch_tracker_on_verify_complete(&wt_fail, 2U, true)); /* anchor 2 missing -> failed */
    assert(wt_fail.outcome == WEBPATCH_OUTCOME_FAILED);
    assert(!webpatch_tracker_on_file_patched(&wt_fail, 4U));
}

static int test_verify_open_ro(const char *path, void *ctx) {
    (void)ctx;
    return open(path, O_RDONLY | O_CLOEXEC);
}

static void write_text_file(const char *path, const char *text) {
    FILE *f = fopen(path, "w");
    assert(f != NULL);
    fputs(text, f);
    fclose(f);
}

static void test_webpatch_verify_walk(void) {
    char root[] = "build/gluon-wp-verify.XXXXXX";
    assert(mkdtemp(root) != NULL);

    char deep[512];
    snprintf(deep, sizeof(deep), "%s/d1/d2/d3/d4/d5", root);
    char mkdir_cmd[600];
    snprintf(mkdir_cmd, sizeof(mkdir_cmd), "%s/d1", root); assert(mkdir(mkdir_cmd, 0755) == 0);
    snprintf(mkdir_cmd, sizeof(mkdir_cmd), "%s/d1/d2", root); assert(mkdir(mkdir_cmd, 0755) == 0);
    snprintf(mkdir_cmd, sizeof(mkdir_cmd), "%s/d1/d2/d3", root); assert(mkdir(mkdir_cmd, 0755) == 0);
    snprintf(mkdir_cmd, sizeof(mkdir_cmd), "%s/d1/d2/d3/d4", root); assert(mkdir(mkdir_cmd, 0755) == 0);
    assert(mkdir(deep, 0755) == 0);

    /* Symlinked .js file at root + real .js file at depth 5 + symlink cycle + dangling symlink. */
    char target_js[512], link_js[512], deep_js[512], cycle_link[512], dangling_link[512];
    snprintf(target_js, sizeof(target_js), "%s/real_target.txt", root);
    write_text_file(target_js, "(0,m.fn)()&&\"#AppProperties_CompatibilityPage\";");
    snprintf(link_js, sizeof(link_js), "%s/sym.js", root);
    assert(symlink("real_target.txt", link_js) == 0);

    snprintf(deep_js, sizeof(deep_js), "%s/deep.js", deep);
    write_text_file(deep_js, "(0,m.fn)()&&\"#Settings_Page_Compatibility\";");

    snprintf(cycle_link, sizeof(cycle_link), "%s/d1/loop", root);
    assert(symlink("..", cycle_link) == 0);
    snprintf(dangling_link, sizeof(dangling_link), "%s/dangling.js", root);
    assert(symlink("does_not_exist.js", dangling_link) == 0);

    char *json = enabler_read_file_bounded("components/enabler/anchors/1794536281.json", 1024 * 1024, NULL);
    assert(json != NULL);
    AnchorDB db;
    char err[192];
    assert(anchor_db_parse_json(json, &db, err, sizeof(err)));
    free(json);

    WebpatchVerifyLimits limits = webpatch_verify_default_limits();
    WebpatchVerifyResult res;
    webpatch_verify_walk(root, &db, &limits, test_verify_open_ro, NULL, NULL, &res);
    assert(res.scan_complete);
    assert(res.disk_mask == 3U); /* anchor 0 from symlink + anchor 1 from depth 5; anchor 2 missing */

    WebpatchTracker wt;
    assert(webpatch_tracker_init(&wt, 3));
    assert(webpatch_tracker_on_verify_complete(&wt, res.disk_mask, res.scan_complete));
    assert(wt.outcome == WEBPATCH_OUTCOME_FAILED);

    /* Bounded depth (max_depth = 3) stops before depth 5 and marks scan_complete = false -> stays pending. */
    WebpatchVerifyLimits shallow = limits;
    shallow.max_depth = 3;
    webpatch_verify_walk(root, &db, &shallow, test_verify_open_ro, NULL, NULL, &res);
    assert(!res.scan_complete);
    assert(webpatch_tracker_init(&wt, 3));
    assert(!webpatch_tracker_on_verify_complete(&wt, res.disk_mask, res.scan_complete));
    assert(wt.outcome == WEBPATCH_OUTCOME_PENDING);

    /* Bounded file count (max_files = 1) marks scan_complete = false -> stays pending. */
    WebpatchVerifyLimits one_file = limits;
    one_file.max_files = 1;
    webpatch_verify_walk(root, &db, &one_file, test_verify_open_ro, NULL, NULL, &res);
    assert(!res.scan_complete);

    unlink(dangling_link);
    unlink(cycle_link);
    unlink(deep_js);
    unlink(link_js);
    unlink(target_js);
    rmdir(deep);
    snprintf(mkdir_cmd, sizeof(mkdir_cmd), "%s/d1/d2/d3/d4", root); rmdir(mkdir_cmd);
    snprintf(mkdir_cmd, sizeof(mkdir_cmd), "%s/d1/d2/d3", root); rmdir(mkdir_cmd);
    snprintf(mkdir_cmd, sizeof(mkdir_cmd), "%s/d1/d2", root); rmdir(mkdir_cmd);
    snprintf(mkdir_cmd, sizeof(mkdir_cmd), "%s/d1", root); rmdir(mkdir_cmd);
    rmdir(root);
}

int main(void) {
    test_macho_scan();
    test_adrp_clobber_and_prologue();
    test_anchor_db();
    test_large_anchor_json();
    test_steamclient_locators();
    test_compat_proto();
    test_webpatch();
    test_env_filter();
    test_status_and_config();
    test_process_classification();
    test_terminate_policy();
    test_dependency_and_io_and_terminate_window();
    test_webpatch_verify_walk();
    printf("enabler unit tests: all passed\n");
    return 0;
}
