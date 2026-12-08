#ifndef GLUON_TEST_H
#define GLUON_TEST_H

#include <stdio.h>
#include <stdlib.h>

static const char *g_gluon_test_name = "<init>";
static int g_gluon_tests_run = 0;

#define GLUON_ASSERT(expr)                                                                                             \
    do {                                                                                                               \
        if (!(expr)) {                                                                                                 \
            fprintf(stderr, "FAIL %s (%s:%d): %s\n", g_gluon_test_name, __FILE__, __LINE__, #expr);                    \
            exit(1);                                                                                                   \
        }                                                                                                              \
    } while (0)

#define GLUON_RUN_TEST(fn)                                                                                             \
    do {                                                                                                               \
        g_gluon_test_name = #fn;                                                                                       \
        fn();                                                                                                          \
        g_gluon_tests_run++;                                                                                           \
    } while (0)

#endif
