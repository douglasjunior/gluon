#include "gluon_test.h"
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

static void test_macho_cstring_lookup(void) {
    const uint8_t cstrings[] = "hello\0CCompatManager::BIsCompatibilityToolEnabled\0tail\0";
    GLUON_ASSERT(macho_find_cstring(cstrings, sizeof(cstrings) - 1, 0x20000, "BIsCompatibilityToolEnabled") == 0);
    GLUON_ASSERT(macho_find_cstring(cstrings, sizeof(cstrings) - 1, 0x20000,
                                    "CCompatManager::BIsCompatibilityToolEnabled") == 0x20006);
}

static void test_macho_adrp_xrefs_and_decode(void) {
    uint8_t text_buf[sizeof(k_arm64_test_insns)];
    encode_insns(k_arm64_test_insns, sizeof(k_arm64_test_insns) / 4, text_buf);

    uint64_t pcs[4];
    GLUON_ASSERT(macho_find_adrp_add_xrefs(text_buf, sizeof(text_buf), 0x10000, 0x20010, pcs, 4) == 1);
    GLUON_ASSERT(pcs[0] == 0x1000c);
    GLUON_ASSERT(macho_find_prologue_back(text_buf, sizeof(text_buf), 0x10000, pcs[0], 64) == 0x10000);

    uint8_t rt = 0, rn = 0;
    uint32_t imm = 0;
    GLUON_ASSERT(macho_decode_ldrb_imm(k_arm64_test_insns[4], &rt, &rn, &imm));
    GLUON_ASSERT(rt == 8 && rn == 19 && imm == 0x810);

    uint64_t target = 0;
    GLUON_ASSERT(macho_decode_bl(k_arm64_test_insns[5], 0x10014, &target) && target == 0x10020);
    GLUON_ASSERT(macho_decode_mov_imm16(k_arm64_test_insns[6], &rt, &imm) && rt == 8 && imm == 2000);
    GLUON_ASSERT(macho_decode_b(k_arm64_test_insns[7], 0x10018 + 4, &target) && target == 0x10024);

    const uint8_t pat[] = {0x08, 0xfa, 0x80, 0x52};
    const uint8_t mask[] = {0xff, 0xff, 0xff, 0xff};
    GLUON_ASSERT(macho_find_pattern(text_buf, sizeof(text_buf), pat, mask, 4) == 6 * 4);
}

static void test_macho_adrp_clobber(void) {
    /* ADRP x0, 0x101000 -> MOVZ w0, #1 -> ADD x0, x0, #0x20 must NOT match 0x101020. */
    uint32_t clobber[4] = {0x90000080u, 0x52800020u, 0x91008000u, 0xd65f03c0u};
    uint8_t clobber_text[sizeof(clobber)];
    encode_insns(clobber, 4, clobber_text);
    uint64_t pcs[2];
    GLUON_ASSERT(macho_find_adrp_add_xrefs(clobber_text, sizeof(clobber_text), 0x1000, 0x11020, pcs, 2) == 0);
}

static void test_macho_prologue_skips_mid_sub_sp(void) {
    /* Mid-function `sub sp, sp, #0x10` without nearby `stp` must be skipped in favor of real prologue. */
    uint32_t pro[6] = {0xd10083ffu, 0xa9017bfdu, 0xd10043ffu, 0x52800020u, 0x910003e0u, 0xd65f03c0u};
    uint8_t pro_text[sizeof(pro)];
    encode_insns(pro, 6, pro_text);
    GLUON_ASSERT(macho_find_prologue_back(pro_text, sizeof(pro_text), 0x2000, 0x2010, 64) == 0x2000);
}

static void assert_missing_key_fails(const char *base_json, const char *key_to_remove) {
    char *copy = strdup(base_json);
    GLUON_ASSERT(copy != NULL);
    char pattern[128];
    snprintf(pattern, sizeof(pattern), "\"%s\":", key_to_remove);
    char *hit = strstr(copy, pattern);
    GLUON_ASSERT(hit != NULL);
    /* Replace the key name with an unknown key so the JSON stays syntactically valid. */
    memcpy(hit + 1, "x", 1);

    AnchorDB bad;
    char err[192];
    GLUON_ASSERT(!anchor_db_parse_json(copy, &bad, err, sizeof(err)));
    GLUON_ASSERT(strstr(err, key_to_remove) != NULL);
    free(copy);
}

static void assert_key_value_rejected(const char *base_json, const char *key,
                                      const char *bad_value_text) {
    char pattern[128];
    snprintf(pattern, sizeof(pattern), "\"%s\":", key);
    const char *hit = strstr(base_json, pattern);
    GLUON_ASSERT(hit != NULL);
    const char *val_start = hit + strlen(pattern);
    while (*val_start == ' ') val_start++;
    const char *val_end = val_start;
    while (*val_end && *val_end != ',' && *val_end != '}' && *val_end != '\n') val_end++;

    size_t prefix_len = (size_t)(val_start - base_json);
    size_t suffix_len = strlen(val_end);
    size_t vlen = strlen(bad_value_text);
    char *copy = (char *)malloc(prefix_len + vlen + suffix_len + 1);
    GLUON_ASSERT(copy != NULL);
    memcpy(copy, base_json, prefix_len);
    memcpy(copy + prefix_len, bad_value_text, vlen);
    memcpy(copy + prefix_len + vlen, val_end, suffix_len + 1);

    AnchorDB bad;
    char err[192];
    GLUON_ASSERT(!anchor_db_parse_json(copy, &bad, err, sizeof(err)));
    GLUON_ASSERT(strstr(err, key) != NULL);
    free(copy);
}

static void test_anchor_db_valid_load(void) {
    char *json = enabler_read_file_bounded("components/enabler/anchors/1794536281.json", 1024 * 1024, NULL);
    GLUON_ASSERT(json != NULL);
    AnchorDB db;
    char err[192];
    GLUON_ASSERT(anchor_db_parse_json(json, &db, err, sizeof(err)));

    GLUON_ASSERT(db.schema_version == 2);
    GLUON_ASSERT(strcmp(db.steam_build, "1794536281") == 0);
    GLUON_ASSERT(strcmp(db.compat_enable.string, "CCompatManager::BIsCompatibilityToolEnabled") == 0);
    GLUON_ASSERT(db.compat_enable.flag_offset == 2064);
    GLUON_ASSERT(db.compat_webui.tools_vec_offset == 800);
    GLUON_ASSERT(db.compat_webui.mappings_map_offset == 1016);
    GLUON_ASSERT(db.compat_webui.reply_msg_type == 147);
    GLUON_ASSERT(db.compat_webui.unverified_layout.hdr_flags_mask == 96);
    GLUON_ASSERT(db.terminate_fallback.kill_timeout_ms == 2000);
    GLUON_ASSERT(db.webpatch_anchor_count == 3);
    GLUON_ASSERT(db.webpatch_gate_scan_back == 160);
    GLUON_ASSERT(strcmp(db.webpatch_replacement, "(!0)") == 0);
    free(json);

    AnchorDB fb;
    GLUON_ASSERT(!anchor_db_load("/nonexistent/anchors", "9999999999", &fb, err, sizeof(err)));
    GLUON_ASSERT(!fb.validated);
}

static void test_anchor_db_missing_keys_and_arch(void) {
    char *json = enabler_read_file_bounded("components/enabler/anchors/1794536281.json", 1024 * 1024, NULL);
    GLUON_ASSERT(json != NULL);

    AnchorDB bad;
    char err[192];
    GLUON_ASSERT(!anchor_db_parse_json("{\"schema_version\":1,\"steam_build\":\"1794536281\"}", &bad, err, sizeof(err)));
    GLUON_ASSERT(!anchor_db_parse_json("{\"schema_version\":2,\"steam_build\":\"1794536281\"}", &bad, err, sizeof(err)));
    assert_missing_key_fails(json, "msg_body_vec_offset");
    assert_missing_key_fails(json, "hdr_flags_mask");
    assert_missing_key_fails(json, "vtable_dtor_slot");
    assert_missing_key_fails(json, "tools_vec_elems_offset");
    assert_missing_key_fails(json, "specify_priority");
    assert_missing_key_fails(json, "cpp_string_sso_flag_offset");
    assert_missing_key_fails(json, "replacement");

    char *bad_arch = strdup(json);
    GLUON_ASSERT(bad_arch != NULL);
    char *arch_hit = strstr(bad_arch, "\"arch\": \"arm64\"");
    GLUON_ASSERT(arch_hit != NULL);
    memcpy(arch_hit, "\"arch\": \"amd64\"", 15);
    GLUON_ASSERT(!anchor_db_parse_json(bad_arch, &bad, err, sizeof(err)));
    GLUON_ASSERT(strcmp(err, "unsupported value for 'arch'") == 0);
    free(bad_arch);
    free(json);
}

static void test_anchor_db_error_messages_and_max_anchors(void) {
    char *json = enabler_read_file_bounded("components/enabler/anchors/1794536281.json", 1024 * 1024, NULL);
    GLUON_ASSERT(json != NULL);

    AnchorDB bad;
    char err[192];
    GLUON_ASSERT(!anchor_db_parse_json("{\"schema_version\":1,\"steam_build\":\"\"}", &bad, err, sizeof(err)));
    GLUON_ASSERT(strcmp(err, "invalid value for 'schema_version'") == 0);

    char *bad_val = strdup(json);
    GLUON_ASSERT(bad_val != NULL);
    char *flag_hit = strstr(bad_val, "\"flag_offset\": 2064");
    GLUON_ASSERT(flag_hit != NULL);
    memcpy(flag_hit, "\"flag_offset\":    0", 19);
    GLUON_ASSERT(!anchor_db_parse_json(bad_val, &bad, err, sizeof(err)));
    GLUON_ASSERT(strcmp(err, "invalid value for 'anchors.compat_enable.flag_offset'") == 0);
    free(bad_val);

    char *bad_syntax = strdup(json);
    GLUON_ASSERT(bad_syntax != NULL);
    char *ce_hit = strstr(bad_syntax, "\"compat_enable\": {");
    GLUON_ASSERT(ce_hit != NULL);
    char *brace_hit = strchr(ce_hit, '{');
    GLUON_ASSERT(brace_hit != NULL);
    brace_hit[1] = ':';
    GLUON_ASSERT(!anchor_db_parse_json(bad_syntax, &bad, err, sizeof(err)));
    GLUON_ASSERT(strcmp(err, "malformed object 'anchors.compat_enable'") == 0);
    free(bad_syntax);

    const char *wp_needle = "\"#Settings_SteamPlay_SteamPlay\"";
    const char *wp_hit = strstr(json, wp_needle);
    GLUON_ASSERT(wp_hit != NULL);
    size_t head_len = (size_t)(wp_hit - json) + strlen(wp_needle);
    size_t nine_cap = strlen(json) + 256;
    char *expanded = (char *)malloc(nine_cap);
    GLUON_ASSERT(expanded != NULL);
    memcpy(expanded, json, head_len);
    snprintf(expanded + head_len, nine_cap - head_len,
             ",\"#A4\",\"#A5\",\"#A6\",\"#A7\",\"#A8\",\"#A9\"%s", json + head_len);
    GLUON_ASSERT(!anchor_db_parse_json(expanded, &bad, err, sizeof(err)));
    GLUON_ASSERT(strstr(err, "webpatch.anchors") != NULL);
    free(expanded);
    free(json);
}

static void test_anchor_db_unverified_layout_bounds(void) {
    char *json = enabler_read_file_bounded("components/enabler/anchors/1794536281.json", 1024 * 1024, NULL);
    GLUON_ASSERT(json != NULL);

    assert_key_value_rejected(json, "req_msg_stack_size", "513");
    assert_key_value_rejected(json, "req_invalid_offset", "288");
    assert_key_value_rejected(json, "msg_header_offset", "92");
    assert_key_value_rejected(json, "msg_type_offset", "93");
    assert_key_value_rejected(json, "msg_body_vec_offset", "92");
    assert_key_value_rejected(json, "tool_entry_stride", "4");
    assert_key_value_rejected(json, "tool_name_offset", "308");
    assert_key_value_rejected(json, "map_node_stride", "4");
    assert_key_value_rejected(json, "map_node_val_offset", "20");
    assert_key_value_rejected(json, "vtable_type_name_slot", "16");
    assert_key_value_rejected(json, "vtable_serialize_slot", "2");
    assert_key_value_rejected(json, "cpp_string_sso_flag_offset", "64");

    free(json);
}

static void test_large_anchor_json(void) {
    char *base_json = enabler_read_file_bounded("components/enabler/anchors/1794536281.json", 1024 * 1024, NULL);
    GLUON_ASSERT(base_json != NULL);
    char *brace = strchr(base_json, '{');
    GLUON_ASSERT(brace != NULL);

    char tmp_dir[] = "build/gluon-anchor-test.XXXXXX";
    GLUON_ASSERT(mkdtemp(tmp_dir) != NULL);
    char anchor_path[256];
    snprintf(anchor_path, sizeof(anchor_path), "%s/1794536281.json", tmp_dir);
    FILE *f = fopen(anchor_path, "w");
    GLUON_ASSERT(f != NULL);
    fprintf(f, "{\"padding\":\"");
    for (int i = 0; i < 10000; i++) fputc('a', f);
    fprintf(f, "\",%s\n", brace + 1);
    fclose(f);
    free(base_json);

    AnchorDB db;
    char err[192];
    GLUON_ASSERT(anchor_db_load(tmp_dir, "1794536281", &db, err, sizeof(err)));
    GLUON_ASSERT(db.validated);
    GLUON_ASSERT(db.compat_enable.flag_offset == 2064);

    GLUON_ASSERT(!anchor_db_load(tmp_dir, "99999999", &db, err, sizeof(err)));
    GLUON_ASSERT(!db.validated);

    unlink(anchor_path);
    rmdir(tmp_dir);
}

static void test_steamclient_locators(void) {
    char *json = enabler_read_file_bounded("components/enabler/anchors/1794536281.json", 1024 * 1024, NULL);
    GLUON_ASSERT(json != NULL);
    AnchorDB db;
    char err[192];
    GLUON_ASSERT(anchor_db_parse_json(json, &db, err, sizeof(err)));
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
    GLUON_ASSERT(ctx.compat_enable.ok);
    GLUON_ASSERT(ctx.compat_enable.func_vm == compat_enable_vm);
    GLUON_ASSERT(ctx.compat_enable.flag_offset == 2064);
    GLUON_ASSERT(ctx.compat_enable.ctor_cset_vm == expected_cset_vm);
    GLUON_ASSERT(ctx.compat_enable.ctor_cset_reg == 8);

    GLUON_ASSERT(ctx.oslist_override.ok);
    GLUON_ASSERT(ctx.oslist_override.func_vm == oslist_vm);

    GLUON_ASSERT(ctx.compat_webui.ok);
    GLUON_ASSERT(ctx.compat_webui.dispatch_vm == dispatch_vm);
    GLUON_ASSERT(ctx.compat_webui.recvpkt_vm == recvpkt_vm);
    GLUON_ASSERT(ctx.compat_webui.broadcast_vm == broadcast_vm);
    GLUON_ASSERT(ctx.compat_webui.specify_vm == specify_vm);
    GLUON_ASSERT(ctx.compat_webui.async_send_vm == async_send_vm);
    GLUON_ASSERT(ctx.compat_webui.tools_vec_offset == 800);
    GLUON_ASSERT(ctx.compat_webui.mappings_map_offset == 1016);
    GLUON_ASSERT(ctx.compat_webui.msg_body_vec_offset == 80);
    GLUON_ASSERT(ctx.compat_webui.reply_msg_type == 147);
    GLUON_ASSERT(ctx.compat_webui.reply_alloc_size == 96);

    GLUON_ASSERT(ctx.terminate.ok);
    GLUON_ASSERT(ctx.terminate.func_vm == term_vm);

    /* Negative checks: wrong flag offset, missing caller, wrong kill timeout. */
    AnchorDB bad_db = db;
    bad_db.compat_enable.flag_offset = 0x999;
    CompatEnableLoc bad_ce;
    GLUON_ASSERT(!steamclient_locate_compat_enable(&sc, &bad_db.compat_enable, &bad_ce));
    GLUON_ASSERT(strcmp(bad_ce.fail_reason, "flag offset mismatch") == 0);

    OslistOverrideLoc bad_os;
    GLUON_ASSERT(!steamclient_locate_oslist_override(&sc, &db.oslist_override, 0, &bad_os));
    GLUON_ASSERT(strcmp(bad_os.fail_reason, "caller check failed") == 0);

    bad_db.terminate_fallback.kill_timeout_ms = 5000;
    TerminateLoc bad_tf;
    GLUON_ASSERT(!steamclient_locate_terminate(&sc, &bad_db.terminate_fallback, &bad_tf));
}

static void test_compat_proto(void) {
    const uint8_t get_req[] = {0x08, 0x88, 0xf7, 0x19};
    uint32_t appid = 0;
    GLUON_ASSERT(compat_proto_decode_get_tools_req(get_req, sizeof(get_req), &appid));
    GLUON_ASSERT(appid == 424840);

    const uint8_t spec_req[] = {
        0x08, 0xbe, 0xe9, 0x11,
        0x12, 0x0c, 'g','l','u','o','n','_','p','r','o','t','o','n'
    };
    char tool[64];
    GLUON_ASSERT(compat_proto_decode_specify_req(spec_req, sizeof(spec_req), &appid, tool, sizeof(tool)));
    GLUON_ASSERT(appid == 292030);
    GLUON_ASSERT(strcmp(tool, "gluon_proton") == 0);

    CompatToolEntry tools[1] = {{
        .name = "gluon_proton", .display_name = "Gluon",
        .is_default = true, .is_active = true, .is_legacy = false, .is_incompatible = false
    }};
    uint8_t resp[256];
    int rlen = compat_proto_encode_get_tools_resp(resp, sizeof(resp), tools, 1, "gluon_proton", "gluon_proton");
    GLUON_ASSERT(rlen > 0);
    GLUON_ASSERT(memmem(resp, (size_t)rlen, "gluon_proton", 12) != NULL);
    GLUON_ASSERT(memmem(resp, (size_t)rlen, "Gluon", 5) != NULL);
    GLUON_ASSERT(compat_proto_replacement_body_alloc_size(41) == 45);
    GLUON_ASSERT(compat_proto_replacement_body_alloc_size(0) == 4);
}

static void test_webpatch(void) {
    GLUON_ASSERT(webpatch_is_target_js_path("/Users/u/Steam/steamui/sp.js"));
    GLUON_ASSERT(webpatch_is_target_js_path("/Users/u/Steam/steamui/chunk-123.js"));
    GLUON_ASSERT(!webpatch_is_target_js_path("/Users/u/Steam/steamui/sp.css"));
    GLUON_ASSERT(!webpatch_is_target_js_path("/Users/u/other/sp.js"));

    char *json = enabler_read_file_bounded("components/enabler/anchors/1794536281.json", 1024 * 1024, NULL);
    GLUON_ASSERT(json != NULL);
    AnchorDB db;
    char err[192];
    GLUON_ASSERT(anchor_db_parse_json(json, &db, err, sizeof(err)));
    free(json);

    GLUON_ASSERT(webpatch_required_anchor_count(NULL) == 0);
    GLUON_ASSERT(webpatch_required_anchor_count(&db) == 3);

    size_t len = 0;
    char *fixture = enabler_read_file_bounded("components/enabler/tests/fixtures/sp_compat_snippet.js", 1024 * 1024,
                                              &len);
    GLUON_ASSERT(fixture != NULL);
    char *out = NULL;
    size_t out_len = 0;
    WebpatchStats stats;
    /* Without a validated anchor DB, webpatch_apply must refuse to patch. */
    GLUON_ASSERT(!webpatch_apply(fixture, len, NULL, &out, &out_len, &stats));
    GLUON_ASSERT(out == NULL && stats.patches_applied == 0);

    GLUON_ASSERT(webpatch_apply(fixture, len, &db, &out, &out_len, &stats));
    GLUON_ASSERT(stats.anchors_matched == 3);
    GLUON_ASSERT(stats.patches_applied == 4);
    GLUON_ASSERT(stats.anchors_found_mask == 7U);
    GLUON_ASSERT(stats.anchors_patched_mask == 7U);
    GLUON_ASSERT(strstr(out, "(0,h.CI)()") == NULL);
    GLUON_ASSERT(strstr(out, "(0,C.CI)()") == NULL);
    GLUON_ASSERT(strstr(out, "(!0)&&Rr.push") != NULL);
    GLUON_ASSERT(strstr(out, "visible:gr&&(!0)") != NULL);
    GLUON_ASSERT(strstr(out, "return(!0)?") != NULL);
    free(out);

    /* Dry-run probe (out_buf == NULL) computes stats without allocating output. */
    WebpatchStats dry_stats;
    GLUON_ASSERT(webpatch_apply(fixture, len, &db, NULL, NULL, &dry_stats));
    GLUON_ASSERT(dry_stats.anchors_matched == 3);
    GLUON_ASSERT(dry_stats.patches_applied == 4);
    GLUON_ASSERT(dry_stats.anchors_patched_mask == 7U);
    free(fixture);

    /* Partial match: only 1 of 3 anchors has a gate; another anchor (>160B away) has no gate. */
    char partial_js[512];
    memset(partial_js, 'x', sizeof(partial_js));
    const char *p1 = "a&&(0,m.fn)()&&\"#AppProperties_CompatibilityPage\";";
    const char *p2 = "\"#Settings_Page_Compatibility\";";
    memcpy(partial_js, p1, strlen(p1));
    memcpy(partial_js + 300, p2, strlen(p2) + 1);
    WebpatchStats pstats;
    GLUON_ASSERT(webpatch_apply(partial_js, 300 + strlen(p2), &db, &out, &out_len, &pstats));
    GLUON_ASSERT(pstats.anchors_matched == 2);
    GLUON_ASSERT(pstats.anchors_found_mask == 3U);
    GLUON_ASSERT(pstats.anchors_patched_mask == 1U);
    free(out);

    const char *unrelated = "console.log('hello steam');";
    GLUON_ASSERT(!webpatch_apply(unrelated, strlen(unrelated), &db, &out, &out_len, &stats));
    GLUON_ASSERT(stats.patches_applied == 0);
    GLUON_ASSERT(stats.anchors_patched_mask == 0U);
    GLUON_ASSERT(out == NULL);

    /* Non-starvation: 40 gated matches of anchor 0 must not starve anchors 1 and 2 out of spans/mask. */
    char many_js[8192];
    size_t mpos = 0;
    for (int i = 0; i < 40; i++) {
        int wn = snprintf(many_js + mpos, sizeof(many_js) - mpos,
                          "(0,m.fn)()&&\"#AppProperties_CompatibilityPage\";");
        GLUON_ASSERT(wn > 0);
        mpos += (size_t)wn;
    }
    int w2 = snprintf(many_js + mpos, sizeof(many_js) - mpos,
                      "(0,m.fn)()&&\"#Settings_Page_Compatibility\";"
                      "(0,m.fn)()&&\"#Settings_SteamPlay_SteamPlay\";");
    GLUON_ASSERT(w2 > 0);
    mpos += (size_t)w2;
    GLUON_ASSERT(webpatch_apply(many_js, mpos, &db, &out, &out_len, &stats));
    GLUON_ASSERT(stats.patches_applied == 42);
    GLUON_ASSERT(stats.anchors_patched_mask == 7U);
    GLUON_ASSERT(strstr(out, "(0,m.fn)()") == NULL);
    free(out);

    /* Invalid anchor count (> WEBPATCH_ANCHOR_MAX) must fail with zeroed stats. */
    AnchorDB bad_wp_db;
    memset(&bad_wp_db, 0, sizeof(bad_wp_db));
    bad_wp_db.webpatch_anchor_count = WEBPATCH_ANCHOR_MAX + 1;
    stats.anchors_patched_mask = 0xffU;
    stats.patches_applied = 99;
    GLUON_ASSERT(!webpatch_apply(many_js, mpos, &bad_wp_db, &out, &out_len, &stats));
    GLUON_ASSERT(stats.anchors_patched_mask == 0U && stats.patches_applied == 0);
}

static void test_env_filter(void) {
    char *env1[] = {"PATH=/usr/bin", "DYLD_INSERT_LIBRARIES=/tmp/libgluon_enabler.dylib", NULL};
    GLUON_ASSERT(env_filter_build("/Applications/Steam.app/Contents/MacOS/steam_osx", env1, "libgluon_enabler.dylib") == NULL);
    GLUON_ASSERT(env_filter_build("/tmp/Steam Helper", env1, "libgluon_enabler.dylib") == NULL);

    char *env_compat[] = {
        "PATH=/usr/bin", "STEAM_COMPAT_DATA_PATH=/tmp/pfx",
        "DYLD_INSERT_LIBRARIES=/tmp/gameoverlayrenderer.dylib:/tmp/libgluon_enabler.dylib",
        "STEAM_DYLD_INSERT_LIBRARIES=/tmp/libgluon_enabler.dylib:/tmp/libgluon_overlay_glfix.dylib",
        "DYLD_INSERT_LIBRARIES=/tmp/libgluon_enabler.dylib", NULL
    };
    char **res_compat = env_filter_build("/tmp/gluon", env_compat, "libgluon_enabler.dylib");
    GLUON_ASSERT(res_compat != NULL);
    GLUON_ASSERT(strcmp(res_compat[2], "DYLD_INSERT_LIBRARIES=/tmp/gameoverlayrenderer.dylib") == 0);
    GLUON_ASSERT(strcmp(res_compat[3], "STEAM_DYLD_INSERT_LIBRARIES=/tmp/libgluon_overlay_glfix.dylib") == 0);
    GLUON_ASSERT(res_compat[4] == NULL);
    env_filter_free(res_compat);

    char *env_single[] = {"PATH=/usr/bin", "DYLD_INSERT_LIBRARIES=/tmp/libgluon_enabler.dylib", NULL};
    char **res_single = env_filter_build("/usr/bin/true", env_single, "libgluon_enabler.dylib");
    GLUON_ASSERT(res_single != NULL && res_single[1] == NULL);
    env_filter_free(res_single);

    char *env_other[] = {"PATH=/usr/bin", "DYLD_INSERT_LIBRARIES=/tmp/a.dylib:/tmp/libgluon_enabler.dylib:/tmp/b.dylib", NULL};
    char **res_other = env_filter_build("/usr/bin/true", env_other, "libgluon_enabler.dylib");
    GLUON_ASSERT(res_other != NULL);
    GLUON_ASSERT(strcmp(res_other[1], "DYLD_INSERT_LIBRARIES=/tmp/a.dylib:/tmp/b.dylib") == 0);
    env_filter_free(res_other);
}

static void test_status_line_format(void) {
    char line[256];
    int n = enabler_format_feature_line(line, sizeof(line), "compat_enable", "ok", "1794536281", "hooked",
                                        "2026-12-06T00:00:00Z");
    GLUON_ASSERT(n > 0);
    GLUON_ASSERT(strcmp(line, "{\"source\":\"enabler\",\"event\":\"feature\",\"feature\":\"compat_enable\","
                              "\"state\":\"ok\",\"steam_build\":\"1794536281\",\"detail\":\"hooked\","
                              "\"time\":\"2026-12-06T00:00:00Z\"}\n") == 0);
}

static void test_manifest_build_parse(void) {
    char build[32];
    GLUON_ASSERT(enabler_parse_manifest_build("\"osx\"\n{\n\t\"version\"\t\t\"1794536281\"\n}\n", build, sizeof(build)));
    GLUON_ASSERT(strcmp(build, "1794536281") == 0);
}

static void test_config_disable_list(void) {
    EnablerConfig cfg;
    memset(&cfg, 0, sizeof(cfg));
    snprintf(cfg.disable_list, sizeof(cfg.disable_list), "webpatch, terminate_fallback");
    GLUON_ASSERT(enabler_config_is_disabled(&cfg, "webpatch"));
    GLUON_ASSERT(enabler_config_is_disabled(&cfg, "terminate_fallback"));
    GLUON_ASSERT(!enabler_config_is_disabled(&cfg, "compat_enable"));
}

static void test_process_classification(void) {
    char *url_argv[] = {"steam_osx", "steam://rungameid/275390", NULL};
    char *shutdown_argv[] = {"steam_osx", "-shutdown", NULL};
    char *plain_argv[] = {"steam_osx", NULL};
    char *helper_argv[] = {"Steam Helper", NULL};
    char *renderer_argv[] = {"Steam Helper", "--type=renderer", NULL};
    GLUON_ASSERT(enabler_classify_process(
               "/Users/u/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steam_osx",
               2, url_argv) == ROLE_STEAM_OSX);
    GLUON_ASSERT(enabler_classify_process("/Applications/Steam.app/Contents/MacOS/steam_osx", 2, url_argv) == ROLE_IGNORE);
    GLUON_ASSERT(enabler_classify_process("/Applications/Steam.app/Contents/MacOS/steam_osx", 2, shutdown_argv) == ROLE_IGNORE);
    GLUON_ASSERT(enabler_classify_process(
               "/Users/u/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steam_osx",
               2, shutdown_argv) == ROLE_IGNORE);
    GLUON_ASSERT(enabler_classify_process("/Applications/Steam.app/Contents/MacOS/steam_osx", 1, plain_argv) == ROLE_STEAM_LAUNCHER);
    GLUON_ASSERT(enabler_classify_process("/tmp/Steam Helper", 1, helper_argv) == ROLE_STEAM_HELPER);
    GLUON_ASSERT(enabler_classify_process("/tmp/Steam Helper", 2, renderer_argv) == ROLE_IGNORE);
}

static void test_terminate_policy(void) {
    const char *rt_dir = "/Users/u/projects/gluon/dist/gluon";
    const char *steam_helper_chain[] = {
        "/Users/u/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/Steam Helper",
        "/Users/u/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steam_osx"
    };
    GLUON_ASSERT(!terminate_is_safe_process_chain(steam_helper_chain, 2, rt_dir));

    const char *dev_shell_chain[] = {"/Users/u/projects/gluon/wine-test/bin/wine", "/bin/zsh"};
    GLUON_ASSERT(!terminate_is_safe_process_chain(dev_shell_chain, 2, rt_dir));

    const char *game_chain[] = {
        "/Users/u/Library/Application Support/Steam/steamapps/common/Guacamelee/game.exe",
        "/Users/u/projects/gluon/dist/gluon/gluon",
        "/Users/u/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steam_osx"
    };
    GLUON_ASSERT(terminate_is_safe_process_chain(game_chain, 3, rt_dir));

    const char *wineserver_chain[] = {
        "/Users/u/projects/gluon/dist/gluon/bin/wineserver",
        "/Users/u/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steam_osx"
    };
    GLUON_ASSERT(terminate_is_safe_process_chain(wineserver_chain, 2, rt_dir));

    const char *unrelated_chain[] = {"/usr/bin/open", "/sbin/launchd"};
    GLUON_ASSERT(!terminate_is_safe_process_chain(unrelated_chain, 2, rt_dir));
}

static void test_dependency_status(void) {
    bool should_skip = false;
    char detail[96];
    GLUON_ASSERT(enabler_dependency_status(FEAT_STATE_OK, "compat_enable", &should_skip, detail, sizeof(detail)));
    GLUON_ASSERT(!enabler_dependency_status(FEAT_STATE_DISABLED, "compat_enable", &should_skip, detail, sizeof(detail)));
    GLUON_ASSERT(should_skip);
    GLUON_ASSERT(strstr(detail, "compat_enable disabled") != NULL);
    GLUON_ASSERT(!enabler_dependency_status(FEAT_STATE_FAILED, "compat_enable", &should_skip, detail, sizeof(detail)));
    GLUON_ASSERT(!should_skip);
    GLUON_ASSERT(strstr(detail, "compat_enable failed") != NULL);
}

static void test_read_fd_bounded(void) {
    char tmp_path[] = "build/gluon-fd-test.XXXXXX";
    int fd = mkstemp(tmp_path);
    GLUON_ASSERT(fd >= 0);
    unlink(tmp_path);
    GLUON_ASSERT(write(fd, "hello-enabler", 13) == 13);
    lseek(fd, 0, SEEK_SET);
    size_t read_len = 0;
    char *fd_buf = enabler_read_fd_bounded(fd, 64, &read_len);
    GLUON_ASSERT(fd_buf != NULL && read_len == 13 && strcmp(fd_buf, "hello-enabler") == 0);
    free(fd_buf);
    lseek(fd, 0, SEEK_SET);
    GLUON_ASSERT(enabler_read_fd_bounded(fd, 8, &read_len) == NULL);
    GLUON_ASSERT(lseek(fd, 0, SEEK_SET) == 0); /* fd still open */
    close(fd);
}

static void test_terminate_action_scan_window(void) {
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
    GLUON_ASSERT(!steamclient_locate_terminate(&sc, &anchor, &loc));
    anchor.action_scan_window = 200;
    GLUON_ASSERT(steamclient_locate_terminate(&sc, &anchor, &loc));
    GLUON_ASSERT(loc.ok && loc.func_vm == term_vm);
}

static void test_webpatch_tracker_state_machine(void) {
    char ui_dir[256];
    GLUON_ASSERT(webpatch_extract_steamui_dir("/Users/u/Steam/steamui/chunks/sp.js", ui_dir, sizeof(ui_dir)));
    GLUON_ASSERT(strcmp(ui_dir, "/Users/u/Steam/steamui") == 0);
    GLUON_ASSERT(!webpatch_extract_steamui_dir("/Users/u/other/sp.js", ui_dir, sizeof(ui_dir)));
    GLUON_ASSERT(webpatch_is_target_js_path("/Users/u/Steam/steamui/chunks/sp.js"));

    WebpatchTracker wt;
    GLUON_ASSERT(!webpatch_tracker_init(&wt, 0));
    GLUON_ASSERT(!webpatch_tracker_init(&wt, WEBPATCH_ANCHOR_MAX + 1));
    GLUON_ASSERT(webpatch_tracker_init(&wt, 3));
    GLUON_ASSERT(wt.outcome == WEBPATCH_OUTCOME_PENDING);
    GLUON_ASSERT(!webpatch_tracker_on_file_patched(&wt, 1U));
    GLUON_ASSERT(wt.outcome == WEBPATCH_OUTCOME_PENDING);
    GLUON_ASSERT(!webpatch_tracker_on_verify_complete(&wt, 0U, false));
    GLUON_ASSERT(wt.outcome == WEBPATCH_OUTCOME_PENDING);
    GLUON_ASSERT(!webpatch_tracker_on_verify_complete(&wt, 6U, true));
    GLUON_ASSERT(wt.outcome == WEBPATCH_OUTCOME_PENDING);
    GLUON_ASSERT(webpatch_tracker_on_file_patched(&wt, 6U));
    GLUON_ASSERT(wt.outcome == WEBPATCH_OUTCOME_OK);
    GLUON_ASSERT(!webpatch_tracker_on_verify_complete(&wt, 0U, true));

    WebpatchTracker wt_fail;
    GLUON_ASSERT(webpatch_tracker_init(&wt_fail, 3));
    GLUON_ASSERT(!webpatch_tracker_on_file_patched(&wt_fail, 1U));
    GLUON_ASSERT(webpatch_tracker_on_verify_complete(&wt_fail, 2U, true));
    GLUON_ASSERT(wt_fail.outcome == WEBPATCH_OUTCOME_FAILED);
    GLUON_ASSERT(!webpatch_tracker_on_file_patched(&wt_fail, 4U));
}

static int test_verify_open_ro(const char *path, void *ctx) {
    (void)ctx;
    return open(path, O_RDONLY | O_CLOEXEC);
}

static void write_text_file(const char *path, const char *text) {
    FILE *f = fopen(path, "w");
    GLUON_ASSERT(f != NULL);
    fputs(text, f);
    fclose(f);
}

static void test_webpatch_verify_walk(void) {
    char root[] = "build/gluon-wp-verify.XXXXXX";
    GLUON_ASSERT(mkdtemp(root) != NULL);

    char deep[512];
    snprintf(deep, sizeof(deep), "%s/d1/d2/d3/d4/d5", root);
    char mkdir_cmd[600];
    snprintf(mkdir_cmd, sizeof(mkdir_cmd), "%s/d1", root); GLUON_ASSERT(mkdir(mkdir_cmd, 0755) == 0);
    snprintf(mkdir_cmd, sizeof(mkdir_cmd), "%s/d1/d2", root); GLUON_ASSERT(mkdir(mkdir_cmd, 0755) == 0);
    snprintf(mkdir_cmd, sizeof(mkdir_cmd), "%s/d1/d2/d3", root); GLUON_ASSERT(mkdir(mkdir_cmd, 0755) == 0);
    snprintf(mkdir_cmd, sizeof(mkdir_cmd), "%s/d1/d2/d3/d4", root); GLUON_ASSERT(mkdir(mkdir_cmd, 0755) == 0);
    GLUON_ASSERT(mkdir(deep, 0755) == 0);

    /* Symlinked .js file at root + real .js file at depth 5 + symlink cycle + dangling symlink. */
    char target_js[512], link_js[512], deep_js[512], cycle_link[512], dangling_link[512];
    snprintf(target_js, sizeof(target_js), "%s/real_target.txt", root);
    write_text_file(target_js, "(0,m.fn)()&&\"#AppProperties_CompatibilityPage\";");
    snprintf(link_js, sizeof(link_js), "%s/sym.js", root);
    GLUON_ASSERT(symlink("real_target.txt", link_js) == 0);

    snprintf(deep_js, sizeof(deep_js), "%s/deep.js", deep);
    write_text_file(deep_js, "(0,m.fn)()&&\"#Settings_Page_Compatibility\";");

    snprintf(cycle_link, sizeof(cycle_link), "%s/d1/loop", root);
    GLUON_ASSERT(symlink("..", cycle_link) == 0);
    snprintf(dangling_link, sizeof(dangling_link), "%s/dangling.js", root);
    GLUON_ASSERT(symlink("does_not_exist.js", dangling_link) == 0);

    char *json = enabler_read_file_bounded("components/enabler/anchors/1794536281.json", 1024 * 1024, NULL);
    GLUON_ASSERT(json != NULL);
    AnchorDB db;
    char err[192];
    GLUON_ASSERT(anchor_db_parse_json(json, &db, err, sizeof(err)));
    free(json);

    WebpatchVerifyLimits limits = webpatch_verify_default_limits();
    WebpatchVerifyResult res;
    webpatch_verify_walk(root, &db, &limits, test_verify_open_ro, NULL, NULL, &res);
    GLUON_ASSERT(res.scan_complete);
    GLUON_ASSERT(res.disk_mask == 3U); /* anchor 0 from symlink + anchor 1 from depth 5; anchor 2 missing */

    WebpatchTracker wt;
    GLUON_ASSERT(webpatch_tracker_init(&wt, 3));
    GLUON_ASSERT(webpatch_tracker_on_verify_complete(&wt, res.disk_mask, res.scan_complete));
    GLUON_ASSERT(wt.outcome == WEBPATCH_OUTCOME_FAILED);

    /* Bounded depth (max_depth = 3) stops before depth 5 and marks scan_complete = false -> stays pending. */
    WebpatchVerifyLimits shallow = limits;
    shallow.max_depth = 3;
    webpatch_verify_walk(root, &db, &shallow, test_verify_open_ro, NULL, NULL, &res);
    GLUON_ASSERT(!res.scan_complete);
    GLUON_ASSERT(webpatch_tracker_init(&wt, 3));
    GLUON_ASSERT(!webpatch_tracker_on_verify_complete(&wt, res.disk_mask, res.scan_complete));
    GLUON_ASSERT(wt.outcome == WEBPATCH_OUTCOME_PENDING);

    /* Bounded file count (max_files = 1) marks scan_complete = false -> stays pending. */
    WebpatchVerifyLimits one_file = limits;
    one_file.max_files = 1;
    webpatch_verify_walk(root, &db, &one_file, test_verify_open_ro, NULL, NULL, &res);
    GLUON_ASSERT(!res.scan_complete);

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
    GLUON_RUN_TEST(test_macho_cstring_lookup);
    GLUON_RUN_TEST(test_macho_adrp_xrefs_and_decode);
    GLUON_RUN_TEST(test_macho_adrp_clobber);
    GLUON_RUN_TEST(test_macho_prologue_skips_mid_sub_sp);
    GLUON_RUN_TEST(test_anchor_db_valid_load);
    GLUON_RUN_TEST(test_anchor_db_missing_keys_and_arch);
    GLUON_RUN_TEST(test_anchor_db_error_messages_and_max_anchors);
    GLUON_RUN_TEST(test_anchor_db_unverified_layout_bounds);
    GLUON_RUN_TEST(test_large_anchor_json);
    GLUON_RUN_TEST(test_steamclient_locators);
    GLUON_RUN_TEST(test_compat_proto);
    GLUON_RUN_TEST(test_webpatch);
    GLUON_RUN_TEST(test_env_filter);
    GLUON_RUN_TEST(test_status_line_format);
    GLUON_RUN_TEST(test_manifest_build_parse);
    GLUON_RUN_TEST(test_config_disable_list);
    GLUON_RUN_TEST(test_process_classification);
    GLUON_RUN_TEST(test_terminate_policy);
    GLUON_RUN_TEST(test_dependency_status);
    GLUON_RUN_TEST(test_read_fd_bounded);
    GLUON_RUN_TEST(test_terminate_action_scan_window);
    GLUON_RUN_TEST(test_webpatch_tracker_state_machine);
    GLUON_RUN_TEST(test_webpatch_verify_walk);
    printf("enabler unit tests: %d passed\n", g_gluon_tests_run);
    return 0;
}
