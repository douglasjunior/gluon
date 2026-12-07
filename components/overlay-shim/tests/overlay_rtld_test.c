#include "gluon_test.h"

#include <dlfcn.h>
#include <stddef.h>

static const char *g_dylib_path = NULL;

static void test_rtld_default_overlay_shim(void) {
    void *h = dlopen(g_dylib_path, RTLD_NOW | RTLD_GLOBAL);
    GLUON_ASSERT(h != NULL);
    void (*fn)(int) = (void (*)(int))dlsym(RTLD_DEFAULT, "gluon_overlay_shim_set_active");
    GLUON_ASSERT(fn != NULL);
    fn(1);
    fn(0);
}

int main(int argc, char **argv) {
    if (argc != 2) {
        fprintf(stderr, "usage: %s <libgluon_overlay_shim.dylib>\n", argv[0]);
        return 2;
    }
    g_dylib_path = argv[1];
    GLUON_RUN_TEST(test_rtld_default_overlay_shim);
    printf("overlay_rtld_test: %d passed\n", g_gluon_tests_run);
    return 0;
}
