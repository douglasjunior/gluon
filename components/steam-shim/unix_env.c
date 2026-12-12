#include "unix_env.h"

#include <stdlib.h>

static const wchar_t k_prefix[] = L"__CX_UNIX_";

wchar_t *gluon_unix_variable_name(const wchar_t *name) {
    size_t prefix = sizeof(k_prefix) / sizeof(k_prefix[0]) - 1;
    size_t length = wcslen(name);
    wchar_t *result = malloc((prefix + length + 1) * sizeof(wchar_t));
    if (result == NULL) return NULL;
    wmemcpy(result, k_prefix, prefix);
    wmemcpy(result + prefix, name, length + 1);
    return result;
}
