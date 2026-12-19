#include "features/native_build_policy.h"

bool native_build_counts(bool steam_native, bool host_platform, uint32_t appid, NativeBuildJudge judge) {
    if (!steam_native || !host_platform) return steam_native;
    return judge(appid) != NATIVE_BUILD_CANNOT_RUN;
}
