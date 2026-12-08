#include "../command_line.h"
#include "gluon_test.h"

#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <wchar.h>

static bool joins_to(const wchar_t *expected, int count, const wchar_t *const *args) {
    wchar_t *line = gluon_command_line(count, args);
    bool same = line != NULL && wcscmp(line, expected) == 0;
    free(line);
    return same;
}

static void test_plain_arguments_are_joined_with_spaces(void) {
    const wchar_t *args[] = {L"C:\\Games\\game.exe", L"-windowed", L"--fps=60"};
    GLUON_ASSERT(joins_to(L"C:\\Games\\game.exe -windowed --fps=60", 3, args));
}

static void test_spaces_tabs_and_empty_arguments_are_quoted(void) {
    const wchar_t *args[] = {L"C:\\Program Files\\g.exe", L"a\tb", L""};
    GLUON_ASSERT(joins_to(L"\"C:\\Program Files\\g.exe\" \"a\tb\" \"\"", 3, args));
}

static void test_embedded_quotes_are_escaped(void) {
    const wchar_t *args[] = {L"say \"hi\"", L"a\"b"};
    GLUON_ASSERT(joins_to(L"\"say \\\"hi\\\"\" \"a\\\"b\"", 2, args));
}

static void test_backslashes_are_doubled_only_before_a_quote(void) {
    /* A trailing backslash would otherwise escape the closing quote. */
    const wchar_t *trailing[] = {L"C:\\My Dir\\"};
    GLUON_ASSERT(joins_to(L"\"C:\\My Dir\\\\\"", 1, trailing));
    const wchar_t *before_quote[] = {L"a\\\"b c"};
    GLUON_ASSERT(joins_to(L"\"a\\\\\\\"b c\"", 1, before_quote));
    const wchar_t *unquoted[] = {L"C:\\dir\\"};
    GLUON_ASSERT(joins_to(L"C:\\dir\\", 1, unquoted));
    const wchar_t *middle[] = {L"a\\\\b c"};
    GLUON_ASSERT(joins_to(L"\"a\\\\b c\"", 1, middle));
}

int main(void) {
    GLUON_RUN_TEST(test_plain_arguments_are_joined_with_spaces);
    GLUON_RUN_TEST(test_spaces_tabs_and_empty_arguments_are_quoted);
    GLUON_RUN_TEST(test_embedded_quotes_are_escaped);
    GLUON_RUN_TEST(test_backslashes_are_doubled_only_before_a_quote);
    printf("steam-shim command line tests: %d passed\n", g_gluon_tests_run);
    return 0;
}
