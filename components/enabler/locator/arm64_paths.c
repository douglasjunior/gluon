#include "locator/arm64_paths.h"

#include <string.h>

static void *target_state(const Arm64Paths *paths, size_t k) {
    return (uint8_t *)paths->target_states + k * paths->state_size;
}

void arm64_paths_init(Arm64Paths *paths, void *state, void *target_states, size_t state_size, Arm64PathJoin join) {
    *paths = (Arm64Paths){
        .state = state, .target_states = target_states, .state_size = state_size, .join = join, .reached = true};
}

bool arm64_paths_at(Arm64Paths *paths, uint64_t pc) {
    for (size_t k = 0; k < paths->pending;) {
        if (paths->target[k] != pc) {
            k++;
            continue;
        }
        if (paths->reached) {
            paths->join(paths->state, target_state(paths, k));
        } else {
            memcpy(paths->state, target_state(paths, k), paths->state_size);
        }
        paths->reached = true;
        size_t last = --paths->pending; /* the last target takes this one's place */
        paths->target[k] = paths->target[last];
        memcpy(target_state(paths, k), target_state(paths, last), paths->state_size);
    }
    return paths->reached;
}

bool arm64_paths_branch(Arm64Paths *paths, uint64_t target) {
    for (size_t k = 0; k < paths->pending; k++) {
        if (paths->target[k] == target) {
            paths->join(target_state(paths, k), paths->state);
            return true;
        }
    }
    if (paths->pending == ARM64_PATHS_MAX) return false;
    paths->target[paths->pending] = target;
    memcpy(target_state(paths, paths->pending++), paths->state, paths->state_size);
    return true;
}

void arm64_paths_stop(Arm64Paths *paths) {
    paths->reached = false;
}

bool arm64_paths_skip(const Arm64Paths *paths) {
    return paths->pending > 0;
}

void arm64_paths_restart(Arm64Paths *paths) {
    paths->pending = 0;
    paths->reached = true;
}
