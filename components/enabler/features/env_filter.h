#ifndef GLUON_ENV_FILTER_H
#define GLUON_ENV_FILTER_H

/* Pure DYLD_INSERT_LIBRARIES filter for spawned child processes.
 * Returns NULL if envp does not need modification, or a newly allocated NULL-terminated envp array. */
char **env_filter_build(const char *path, char *const envp[], const char *enabler_name);
void env_filter_free(char **envp);

#endif
