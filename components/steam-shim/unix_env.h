#ifndef GLUON_UNIX_ENV_H
#define GLUON_UNIX_ENV_H

#include <wchar.h>

/* Wine turns a variable named "__CX_UNIX_<NAME>" in the environment of a process it starts into <NAME> in that
 * process's Unix environment, and only there: it is how a Windows process sets a Unix variable for one child, such as
 * DYLD_INSERT_LIBRARIES for the game and not for wineserver. Returns the Windows variable name for the Unix variable
 * `name`, a string to free, or NULL when out of memory. */
wchar_t *gluon_unix_variable_name(const wchar_t *name);

#endif
