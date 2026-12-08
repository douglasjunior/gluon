#include "command_line.h"

#include <stdbool.h>
#include <stdlib.h>

static bool needs_quotes(const wchar_t *arg) {
    return arg[0] == L'\0' || wcspbrk(arg, L" \t\n\v\"") != NULL;
}

/* Appends arg to out (NULL to only count) and returns how many characters that takes. */
static size_t append_arg(wchar_t *out, const wchar_t *arg) {
    size_t n = 0;
#define PUT(ch)                                                                                                        \
    do {                                                                                                               \
        if (out) out[n] = (ch);                                                                                        \
        n++;                                                                                                           \
    } while (0)
    if (!needs_quotes(arg)) {
        for (const wchar_t *p = arg; *p; p++) PUT(*p);
        return n;
    }
    PUT(L'"');
    for (const wchar_t *p = arg;; p++) {
        size_t backslashes = 0;
        while (*p == L'\\') {
            backslashes++;
            p++;
        }
        /* Backslashes are literal unless a quote follows: then each is doubled, plus one for an embedded quote. */
        size_t copies = *p == L'\0' ? backslashes * 2 : *p == L'"' ? backslashes * 2 + 1 : backslashes;
        for (size_t i = 0; i < copies; i++) PUT(L'\\');
        if (*p == L'\0') break;
        PUT(*p);
    }
    PUT(L'"');
#undef PUT
    return n;
}

wchar_t *gluon_command_line(int count, const wchar_t *const *args) {
    size_t length = 0;
    for (int i = 0; i < count; i++) length += append_arg(NULL, args[i]) + 1;
    wchar_t *line = malloc((length + 1) * sizeof(wchar_t));
    if (!line) return NULL;
    size_t n = 0;
    for (int i = 0; i < count; i++) {
        if (i > 0) line[n++] = L' ';
        n += append_arg(line + n, args[i]);
    }
    line[n] = L'\0';
    return line;
}
