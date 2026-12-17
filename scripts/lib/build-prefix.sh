# shellcheck shell=bash
# The steps shared by the scripts that build libraries into a prefix from pinned source archives (build-wine-libs.sh,
# build-gstreamer.sh, build-llvm.sh): fetch and unpack each archive, build it, log it, and rebuild the prefix only when
# its stamp changed, or copy it from another worktree that built the same stamp. Source it after lib/common.sh, never
# execute it:
#   source "$(dirname "${BASH_SOURCE[0]}")/lib/build-prefix.sh"
#
# The sourcing script defines, before it calls anything here:
#   PFX                  the prefix the libraries are installed into; it holds .gluon-stamp, the stamp of its inputs
#   SRC_DIR              where sources are unpacked while building, removed afterwards
#   LIBS                 the libraries in build order, each a component of sbom.cdx.json
#   build_<name>         one function per library (dashes in the name become underscores), run with the unpacked
#                        source as the current directory
#   configure_build_environment   exports what the builds need; it calls export_toolchain
# and may define after_library_build, run in the same directory once a library is built.
#
# It provides DL, LOGS, DEPS, JOBS, OUT, export_toolchain, prefix_inputs_stamp, macho_deps and build_prefix_if_stale.
# Bash 3.2 compatible.

[[ -z "${_GLUON_BUILD_PREFIX_SH:-}" ]] || return 0
_GLUON_BUILD_PREFIX_SH=1

readonly DL="$ROOT/build/dl"
readonly LOGS="$LOGS_DIR"
readonly DEPS="$ROOT/scripts/deps.sh" # URLs and sha256 pins live in sbom.cdx.json
# The runtime tree the libraries are staged in.
readonly OUT="$DIST"
JOBS="$(cpu_count)"
# shellcheck disable=SC2034 # read by the build_<name> functions of the scripts that source this file
readonly JOBS

# export_toolchain [linker flags]: builds code for the variant's MAC_ARCH and Gluon's minimum macOS, with the
# linker flags (one string) added to LDFLAGS.
export_toolchain() {
  local min extra_ldflags="${1:-}"
  min="$(min_macos)"
  export CC="clang -arch $MAC_ARCH" CXX="clang++ -arch $MAC_ARCH" MACOSX_DEPLOYMENT_TARGET="$min"
  export CFLAGS="-O2 -mmacosx-version-min=$min" LDFLAGS="-mmacosx-version-min=$min${extra_ldflags:+ $extra_ldflags}"
}

# prefix_inputs_stamp <build script> <component>...: what decides the prefix's contents: the pinned archives, the
# build script and this file (the build flags), the deployment target, and the target arch (when non-default).
prefix_inputs_stamp() {
  local script="$1" build_flags arch_suffix=""
  shift
  build_flags="$(cat "$script" "${BASH_SOURCE[0]}" | shasum -a 256 | cut -d' ' -f1)"
  if [[ "$MAC_ARCH" != x86_64 ]]; then
    arch_suffix="+$MAC_ARCH"
  fi
  printf '%s+%s+macos%s%s\n' "$("$DEPS" hash "$@")" "$build_flags" "$(min_macos)" "$arch_suffix"
}

# build_library <name>: unpacks the pinned archive and runs build_<name> in its source directory, with the output in
# build/logs/<name>.log.
build_library() {
  local name="$1" version archive
  version="$("$DEPS" get "$name" version)"
  archive="$("$DEPS" fetch "$name" "$DL/$("$DEPS" get "$name" file)")"
  # Whatever the archive's top directory is called (llvm-project-15.0.7.src), the source is <name>-<version>.
  mkdir -p "$SRC_DIR/$name-$version"
  tar -C "$SRC_DIR/$name-$version" --strip-components=1 -xf "$archive"
  log "$name (log: build/logs/$name.log)"
  # A background subshell keeps `set -e` in force for every command of the build. Called from an `if` or `||`, bash
  # would ignore it and report only the status of the last command.
  (
    set -e
    cd "$SRC_DIR/$name-$version"
    "build_${name//-/_}"
    if declare -F after_library_build >/dev/null; then after_library_build; fi
  ) >"$LOGS/$name.log" 2>&1 &
  wait $! || die "$name failed, see build/logs/$name.log"
}

# macho_deps <file>: the install names a Mach-O file links against that are not part of macOS (its own install name
# is not one of them).
macho_deps() {
  local id
  id="$(otool -D "$1" | sed -n 2p)"
  otool -L "$1" | sed -n 's/^[[:space:]]\([^ ]*\) (.*/\1/p' | grep -v -E '^(/usr/lib/|/System/)' \
    | grep -v -x -F -e "${id:-/}" || true
}

# make_pkgconfig_relocatable: writes the prefix's absolute path in every pkg-config file as the file's own location
# (pkg-config's ${pcfiledir}, two directories below the prefix), so what pkg-config prints follows the prefix: into
# another worktree that copies it, or behind the relative path Wine's configure finds it through.
make_pkgconfig_relocatable() {
  local pc line
  # shellcheck disable=SC2016 # ${pcfiledir} is pkg-config's variable, written literally
  local here='${pcfiledir}/../..'
  for pc in "$PFX"/lib/pkgconfig/*.pc "$PFX"/share/pkgconfig/*.pc; do
    [[ -f "$pc" ]] || continue
    while IFS= read -r line || [[ -n "$line" ]]; do
      printf '%s\n' "${line//"$PFX"/$here}"
    done <"$pc" >"$pc.tmp"
    mv "$pc.tmp" "$pc"
  done
}

# build_prefix_if_stale <stamp> <what>: builds every library of LIBS into a fresh PFX unless PFX already holds <stamp>
# or another worktree has a prefix built with the same stamp (reuse_from_worktree).
build_prefix_if_stale() {
  local stamp="$1" what="$2" name
  mkdir -p "$DL" "$LOGS" "$OUT/lib"
  if stamp_matches "$PFX" "$stamp"; then
    log "$what already built"
    return 0
  fi
  if reuse_from_worktree "$stamp" "$PFX"; then
    return 0
  fi
  rm -rf "$PFX" "$SRC_DIR"
  mkdir -p "$PFX" "$SRC_DIR"
  configure_build_environment
  for name in "${LIBS[@]}"; do
    build_library "$name"
  done
  rm -rf "$SRC_DIR"
  make_pkgconfig_relocatable
  printf '%s\n' "$stamp" >"$PFX/.gluon-stamp"
}
