#include "gluon_test.h"
#include "tools/steamui_check.h"

#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define UI_DIR GLUON_TEST_TMP "/steamui_check/steamui"

static AnchorDB test_db(void) {
    AnchorDB db = {0};
    snprintf(db.webpatch_anchors[0], sizeof(db.webpatch_anchors[0]), "#First");
    snprintf(db.webpatch_anchors[1], sizeof(db.webpatch_anchors[1]), "#Second");
    db.webpatch_anchor_count = 2;
    db.webpatch_gate_scan_back = 64;
    snprintf(db.webpatch_replacement, sizeof(db.webpatch_replacement), "(!0)");
    return db;
}

static void write_file(const char *path, const char *text) {
    FILE *f = fopen(path, "w");
    GLUON_ASSERT(f != NULL);
    GLUON_ASSERT(fputs(text, f) >= 0);
    GLUON_ASSERT(fclose(f) == 0);
}

static void reset_dir(void) {
    mkdir(GLUON_TEST_TMP "/steamui_check", 0755);
    mkdir(UI_DIR, 0755);
    mkdir(UI_DIR "/sub", 0755);
    unlink(UI_DIR "/a.js");
    unlink(UI_DIR "/sub/b.js");
    unlink(UI_DIR "/c.css");
}

static void test_anchors_patched_in_different_scripts_pass(void) {
    reset_dir();
    write_file(UI_DIR "/a.js", "x=(0,a.b)()&&\"#First\"");
    write_file(UI_DIR "/sub/b.js", "import{a as g}from\"./c.js\";x=g()&&\"#Second\";y=\"#First\"");
    AnchorDB db = test_db();
    SteamuiCheck check;
    GLUON_ASSERT(steamui_check_dir(UI_DIR, &db, &check));
    GLUON_ASSERT(check.scripts == 2);
    GLUON_ASSERT(check.seen == 3U && check.patched == 3U);
    GLUON_ASSERT(steamui_check_passed(&check, &db));
}

static void test_anchor_without_a_gate_or_outside_scripts_fails(void) {
    reset_dir();
    write_file(UI_DIR "/a.js", "x=\"#First\"");
    write_file(UI_DIR "/c.css", "x=(0,a.b)()&&\"#Second\"");
    AnchorDB db = test_db();
    SteamuiCheck check;
    GLUON_ASSERT(steamui_check_dir(UI_DIR, &db, &check));
    GLUON_ASSERT(check.scripts == 1);
    GLUON_ASSERT(check.seen == 1U && check.patched == 0U);
    GLUON_ASSERT(!steamui_check_passed(&check, &db));
}

static void test_unreadable_directory_is_an_error(void) {
    AnchorDB db = test_db();
    SteamuiCheck check;
    GLUON_ASSERT(!steamui_check_dir(GLUON_TEST_TMP "/steamui_check/absent/steamui", &db, &check));
}

int main(void) {
    GLUON_RUN_TEST(test_anchors_patched_in_different_scripts_pass);
    GLUON_RUN_TEST(test_anchor_without_a_gate_or_outside_scripts_fails);
    GLUON_RUN_TEST(test_unreadable_directory_is_an_error);
    printf("%d steamui_check tests passed\n", g_gluon_tests_run);
    return 0;
}
