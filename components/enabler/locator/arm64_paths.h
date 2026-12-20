#ifndef GLUON_ARM64_PATHS_H
#define GLUON_ARM64_PATHS_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* The paths of a forward scan through code that branches only forward: the state on the path that reaches the
 * current instruction, and for each branch target ahead the join of the states every branch to it carries. Where
 * paths meet, the state is their join. The caller owns the state's type, through its size, its join function and
 * the storage for one state per target. */
enum { ARM64_PATHS_MAX = 8 }; /* branch targets ahead at once */

/* Leaves in into only what both into and other know. */
typedef void (*Arm64PathJoin)(void *into, const void *other);

typedef struct {
    void *state;         /* the state of the path at the current instruction */
    void *target_states; /* ARM64_PATHS_MAX states, one per target */
    size_t state_size;
    Arm64PathJoin join;
    uint64_t target[ARM64_PATHS_MAX];
    size_t pending; /* targets ahead */
    bool reached;   /* whether a path reaches the current instruction */
} Arm64Paths;

void arm64_paths_init(Arm64Paths *paths, void *state, void *target_states, size_t state_size, Arm64PathJoin join);

/* Before the instruction at pc, called for every instruction in order: joins the branches that land there into the
 * state. Whether a path reaches pc. */
bool arm64_paths_at(Arm64Paths *paths, uint64_t pc);

/* A branch to target, ahead of the current instruction, taken with the current state; false when ARM64_PATHS_MAX
 * other targets are already ahead. */
bool arm64_paths_branch(Arm64Paths *paths, uint64_t target);

/* After an instruction that does not fall through (b, ret, br): no path reaches the next one, unless a branch does. */
void arm64_paths_stop(Arm64Paths *paths);

/* Whether a branch from before the current instruction lands past it: some path skips the instruction. */
bool arm64_paths_skip(const Arm64Paths *paths);

/* Forgets every branch ahead: the paths that matter start here, with the current state. */
void arm64_paths_restart(Arm64Paths *paths);

#endif
