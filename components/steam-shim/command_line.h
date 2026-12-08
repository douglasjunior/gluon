#ifndef GLUON_COMMAND_LINE_H
#define GLUON_COMMAND_LINE_H

#include <wchar.h>

/* Joins args into one Windows command line that the Microsoft C runtime (and CommandLineToArgvW) splits back into
 * the same arguments: an argument is quoted when it is empty or holds a space, tab, newline or quote, and inside
 * quotes a quote is escaped with a backslash, as are the backslashes that come before a quote or the closing quote.
 * Returns a string to free, or NULL when out of memory. */
wchar_t *gluon_command_line(int count, const wchar_t *const *args);

#endif
