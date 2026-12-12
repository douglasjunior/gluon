#include "../unix_env.h"
#include "gluon_test.h"

#include <stdlib.h>

static void test_the_unix_variable_gets_wines_promotion_prefix(void) {
    wchar_t *name = gluon_unix_variable_name(L"DYLD_INSERT_LIBRARIES");
    GLUON_ASSERT(name != NULL);
    GLUON_ASSERT(wcscmp(name, L"__CX_UNIX_DYLD_INSERT_LIBRARIES") == 0);
    free(name);
}

int main(void) {
    GLUON_RUN_TEST(test_the_unix_variable_gets_wines_promotion_prefix);
    printf("unix_env: %d tests passed\n", g_gluon_tests_run);
    return 0;
}
