#ifndef GLUON_TERMINATE_POLICY_H
#define GLUON_TERMINATE_POLICY_H

#include <stdbool.h>
#include <stddef.h>

/* Returns true iff chain_paths[0] is not a Steam binary and at least one path in chain_paths
 * (before any Steam binary) is under gluon_runtime_dir or under a Steam library steamapps/common/ dir. */
bool terminate_is_safe_process_chain(const char *const *chain_paths, size_t chain_len, const char *gluon_runtime_dir);

#endif
