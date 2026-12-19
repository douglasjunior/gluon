#include "features/native_build_policy.h"

NativeBuildVerdict native_build_verdict(bool app_found, bool os_in_scope, bool build_supports_os) {
    if (!app_found) return NATIVE_BUILD_UNKNOWN;
    return os_in_scope && !build_supports_os ? NATIVE_BUILD_CANNOT_RUN : NATIVE_BUILD_RUNS;
}

bool native_build_counts(bool steam_native, bool host_platform, uint32_t appid, NativeBuildJudge judge) {
    if (!steam_native || !host_platform) return steam_native;
    return judge(appid) != NATIVE_BUILD_CANNOT_RUN;
}
