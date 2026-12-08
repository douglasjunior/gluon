#ifndef GLUON_ENABLER_TEXT_H
#define GLUON_ENABLER_TEXT_H

#include <ctype.h>
#include <stdbool.h>
#include <stddef.h>

typedef struct {
    const char *p;
} TextCursor;

static inline void text_skip_ws(TextCursor *c) {
    while (*c->p && isspace((unsigned char)*c->p))
        c->p++;
}

static inline bool text_parse_quoted_string(TextCursor *c, char *out, size_t out_size) {
    text_skip_ws(c);
    if (*c->p != '"') return false;
    c->p++;
    size_t i = 0;
    while (*c->p && *c->p != '"') {
        unsigned char ch = (unsigned char)*c->p++;
        if (ch == '\\') {
            char esc = *c->p++;
            if (!esc) return false;
            switch (esc) {
            case 'n':
                ch = '\n';
                break;
            case 'r':
                ch = '\r';
                break;
            case 't':
                ch = '\t';
                break;
            default:
                ch = (unsigned char)esc;
                break;
            }
        }
        if (out && i + 1 < out_size) out[i++] = (char)ch;
    }
    if (*c->p != '"') return false;
    c->p++;
    if (out && out_size > 0) out[i] = '\0';
    return true;
}

#endif
