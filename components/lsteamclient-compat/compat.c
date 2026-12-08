/* Gluon: string helpers the lsteamclient Unix half expects from Wine's inline headers.
 *
 * unixlib.cpp is built with -DWINE_NO_INLINE_STRING (Wine's non-inline string macros collide
 * with the macOS libc++ headers), which leaves lstrlenW/lstrcpynA as undefined symbols. dlopen
 * of lsteamclient.so then fails with "symbol not found in flat namespace '_lstrcpynA'". */
#define WINE_NO_INLINE_STRING
#include <stdarg.h>
#include "windef.h"
#include "winbase.h"

INT WINAPI lstrlenW(LPCWSTR str) {
    INT len = 0;
    if (!str) return 0;
    while (str[len])
        len++;
    return len;
}

LPSTR WINAPI lstrcpynA(LPSTR dst, LPCSTR src, INT n) {
    LPSTR p = dst;
    if (n <= 0) return dst;
    while (--n && *src)
        *p++ = *src++;
    *p = 0;
    return dst;
}
