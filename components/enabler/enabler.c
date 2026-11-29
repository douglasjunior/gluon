// Gluon enabler: a dylib loaded into the macOS Steam client process.
// Scope of this version: on load it makes sure the "gluon" tool directory exists under
// ~/Library/Application Support/Steam/compatibilitytools.d/ and points at the installed runner.
// Hooking the client's compatibility manager is based on NotProton's signature-resolving hooks
// and is tracked in docs/STATUS.md.
#include <dlfcn.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define GLUON_LOG(...) do { fprintf(stderr, "[gluon-enabler] " __VA_ARGS__); fputc('\n', stderr); } while (0)

static int file_exists(const char *path)
{
    struct stat st;
    return stat(path, &st) == 0;
}

// Resolves the runner directory: $GLUON_ROOT, or the directory that holds this dylib's parent.
static int runner_dir(char *out, size_t size)
{
    const char *env = getenv("GLUON_ROOT");
    if (env && *env) {
        snprintf(out, size, "%s", env);
        return 1;
    }
    Dl_info info;
    char resolved[PATH_MAX];
    if (dladdr((void *)&runner_dir, &info) && info.dli_fname && realpath(info.dli_fname, resolved)) {
        char *slash = strrchr(resolved, '/');       // .../lib/libgluon_enabler.dylib
        if (slash) { *slash = 0; slash = strrchr(resolved, '/'); }
        if (slash) { *slash = 0; snprintf(out, size, "%s", resolved); return 1; }
    }
    return 0;
}

__attribute__((constructor)) static void gluon_enabler_init(void)
{
    const char *home = getenv("HOME");
    char root[PATH_MAX], tools[PATH_MAX], link[PATH_MAX], probe[PATH_MAX];
    if (!home) return;
    if (!runner_dir(root, sizeof root)) { GLUON_LOG("cannot locate runner directory"); return; }

    snprintf(probe, sizeof probe, "%s/compatibilitytool.vdf", root);
    if (!file_exists(probe)) { GLUON_LOG("no compatibilitytool.vdf in %s", root); return; }

    snprintf(tools, sizeof tools, "%s/Library/Application Support/Steam/compatibilitytools.d", home);
    snprintf(link, sizeof link, "%s/gluon", tools);
    if (!file_exists(link)) {
        mkdir(tools, 0755);
        if (symlink(root, link) == 0) GLUON_LOG("registered tool directory %s -> %s", link, root);
        else GLUON_LOG("could not create %s", link);
    } else {
        GLUON_LOG("tool directory already registered");
    }
}
