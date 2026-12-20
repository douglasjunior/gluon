#ifndef GLUON_NATIVE_BUILD_POLICY_H
#define GLUON_NATIVE_BUILD_POLICY_H

#include <stdbool.h>
#include <stdint.h>

/* What Steam's own rule says about an app's build for macOS. */
typedef enum {
    NATIVE_BUILD_UNKNOWN, /* Steam does not know the app */
    NATIVE_BUILD_RUNS,
    NATIVE_BUILD_CANNOT_RUN,
} NativeBuildVerdict;

/* Steam's rule for an app Steam knows, as its app state applies it without its test that `oslist` names `macos` (ADR
 * 0064): a build cannot run when this macOS is one the rule covers (Steam's OS type comparison holds for it) and
 * Steam's build check says the build does not support it. */
NativeBuildVerdict native_build_verdict(bool os_in_scope, bool build_supports_os);

/* Asks Steam about the app; native_build_counts calls it only when the answer decides. */
typedef NativeBuildVerdict (*NativeBuildJudge)(uint32_t appid);

/* The answer of Steam's platform check once native_build_check has its say (ADR 0064). steam_native is Steam's own
 * answer; host_platform says whether Steam judged the app's build for macOS (the invalid-platform tracking, which
 * decides whether the default compatibility tool applies) or the platform of the tool it runs with (the app state,
 * which gates the launch). Only a "native" answer about the macOS build changes, and only when that build cannot run
 * on this macOS. */
bool native_build_counts(bool steam_native, bool host_platform, uint32_t appid, NativeBuildJudge judge);

#endif
