#!/bin/bash
# Finds out when Valve publishes a macOS Steam client that no anchor file is for, and whether Gluon's enabler still
# finds what it needs in it (anchor-maintenance.md, "Automatic check"). .github/workflows/steam-client.yml runs
# it daily.
#
# Usage: ./scripts/check-steam-client.sh [--dry-run] [--out <dir>] [--anchors-dir <dir>]
#        ./scripts/check-steam-client.sh --publish <dir>
#
# The check reads Valve's binaries and --publish writes to GitHub, so the workflow runs them in separate jobs; the only
# thing that goes from one to the other is results.json, which --publish trusts no more than a download.
#
# Environment: GH_TOKEN or a gh login and, in GitHub Actions, GH_REPO (only to open pull requests and issues).
# Bash 3.2 compatible (macOS /bin/bash).
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

usage() {
  comment_block <<'USAGE'
Finds out when Valve publishes a macOS Steam client that no anchor file is for, and whether Gluon's enabler still
finds what it needs in it (anchor-maintenance.md, "Automatic check").

Usage: ./scripts/check-steam-client.sh [--dry-run] [--out <dir>] [--anchors-dir <dir>]
       ./scripts/check-steam-client.sh --publish <dir>
  --dry-run            check and print what would be opened; write nothing to GitHub
  --out <dir>          keep the results (results.json) in <dir>, a new or empty directory
  --anchors-dir <dir>  compare with the anchor files of <dir> instead of components/enabler/anchors
  --publish <dir>      only open the pull requests and issues of the results a check left in <dir>

Without --dry-run or --publish, checks and then publishes, which needs gh.
USAGE
}

readonly CDN=https://client-update.steamstatic.com
readonly CHANNELS="stable beta"
readonly ANCHORS_PATH=components/enabler/anchors
# The packages of the client manifest that hold what the probe reads.
readonly PACKAGES="bins_client_osx bins_osx steamui_websrc_all"
# Valve's Developer ID signature.
readonly VALVE_REQUIREMENT='=anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = "MXGJJ98X76"'
# Marks the pull requests and issues this script opens; only collaborators can set a label.
readonly LABEL=steam-client
readonly MAX_MANIFEST_BYTES=1048576
readonly MAX_PACKAGE_BYTES=536870912
readonly RESULTS=results.json
readonly MAX_RESULTS_BYTES=262144
readonly MAX_PROBE_CHARS=32768

ANCHORS_DIR="$ROOT/$ANCHORS_PATH"
WORK=""
OUT=""
REFERENCE=""
REFERENCE_BUILD=""

summary() {
  echo "$*"
  [[ -z "${GITHUB_STEP_SUMMARY:-}" ]] || echo "$*" >>"$GITHUB_STEP_SUMMARY"
}

# fetch <url> <file> <max bytes>
fetch() {
  curl -fsS --proto '=https' --retry 3 --connect-timeout 30 --max-time 900 --max-filesize "$3" -o "$2" "$1" ||
    die "could not download $1"
}

# manifest_values <manifest>: prints "block/.../key<TAB>value" for every value of a Steam client manifest (Valve's
# text KeyValues, one token or pair per line). Fails on any other line and on unbalanced blocks.
manifest_values() {
  awk '
    function bad() { failed = 1; exit 1 }
    { sub(/\r$/, ""); sub(/^[ \t]+/, ""); sub(/[ \t]+$/, "") }
    $0 == "" { next }
    $0 == "{" { if (name == "") bad(); path[++depth] = name; name = ""; next }
    $0 == "}" { if (depth == 0 || name != "") bad(); depth--; next }
    /^"[^"]*"$/ { if (name != "") bad(); name = substr($0, 2, length($0) - 2); next }
    /^"[^"]*"[ \t]+"[^"]*"$/ {
      if (name != "" || depth == 0) bad()
      split($0, part, "\"")
      key = path[1]
      for (i = 2; i <= depth; i++) key = key "/" path[i]
      printf "%s/%s\t%s\n", key, part[2], part[4]
      next
    }
    { bad() }
    END { if (failed || depth != 0 || name != "") exit 1 }
  ' "$1"
}

# manifest_value <values file> <key> <regex>: the one value of <key>, which must match <regex>.
manifest_value() {
  local value
  value="$(awk -F '\t' -v key="$2" '$1 == key { print $2 }' "$1")"
  [[ "$value" =~ $3 ]] || die "unexpected manifest format: no usable $2 in $(basename "$1")"
  printf '%s\n' "$value"
}

# fetch_manifest <channel>: leaves the channel's manifest values in $WORK/<channel>.values.
fetch_manifest() {
  local name=steam_client_osx
  [[ "$1" != beta ]] || name=steam_client_publicbeta_osx
  fetch "$CDN/$name" "$WORK/$1.manifest" "$MAX_MANIFEST_BYTES"
  manifest_values "$WORK/$1.manifest" >"$WORK/$1.values" || die "unexpected manifest format: $CDN/$name"
}

# fetch_package <values file> <package> <zip>: downloads a package and checks it against the manifest.
fetch_package() {
  local file size sha
  file="$(manifest_value "$1" "osx/$2/file" "^$2\\.zip\\.[0-9a-f]+\$")"
  size="$(manifest_value "$1" "osx/$2/size" '^[0-9]+$')"
  sha="$(manifest_value "$1" "osx/$2/sha2" '^[0-9a-f]{64}$')"
  log "Downloading $2 ($size bytes)"
  fetch "$CDN/$file" "$3" "$MAX_PACKAGE_BYTES"
  [[ "$(wc -c <"$3" | tr -d ' ')" == "$size" && "$(sha256_file "$3")" == "$sha" ]] ||
    die "$file does not match the size and SHA-256 of the manifest"
}

# Members are written through stdout to paths chosen here, so nothing in an archive decides where a file goes and no
# link of it is created.
# extract_member <zip> <member> <file>
extract_member() {
  unzip -p "$1" "$2" >"$3" && [[ -s "$3" ]] || die "$(basename "$1") has no $2"
}

# extract_scripts <zip> <dir>: the UI's scripts, under <dir>/steamui.
extract_scripts() {
  local member count=0
  unzip -Z1 "$1" >"$2/members" || die "cannot list $(basename "$1")"
  grep -E '^steamui/([A-Za-z0-9_~.-]+/)*[A-Za-z0-9_~.-]+\.js$' "$2/members" >"$2/scripts" || true
  while IFS= read -r member; do
    case "/$member/" in */../* | */./*) die "$(basename "$1") has a member named $member" ;; esac
    mkdir -p "$2/$(dirname "$member")"
    extract_member "$1" "$member" "$2/$member"
    count=$((count + 1))
  done <"$2/scripts"
  [[ "$count" -gt 0 ]] || die "$(basename "$1") has no steamui script"
}

# verify_signature <binary>: every architecture must carry Valve's signature. One at a time: codesign fails with "An
# internal error has occurred" on the universal steamclient.dylib as a whole.
verify_signature() {
  local arch archs
  archs="$(lipo -archs "$1")" || die "$(basename "$1") is not a Mach-O file"
  for arch in $archs; do
    codesign --verify --strict --architecture "$arch" -R "$VALVE_REQUIREMENT" "$1" ||
      die "$(basename "$1") ($arch) does not carry Valve's Developer ID signature"
  done
}

# anchor_value <anchor file> <key>
anchor_value() { jq -er ".$2" "$1" || die "$1 has no $2"; }

# Sets REFERENCE and REFERENCE_BUILD to the anchor file of the newest build.
find_reference() {
  local file build
  for file in "$ANCHORS_DIR"/*.json; do
    [[ -f "$file" ]] || die "no anchor file in $ANCHORS_DIR"
    build="$(anchor_value "$file" steam_build)"
    [[ "$build" =~ ^[0-9]+$ ]] || die "$file: steam_build is not a number"
    if [[ -z "$REFERENCE" || "$build" -gt "$REFERENCE_BUILD" ]]; then
      REFERENCE="$file"
      REFERENCE_BUILD="$build"
    fi
  done
}

# anchor_of_build <build>: prints the anchor file of that build, if there is one.
anchor_of_build() {
  local file build
  for file in "$ANCHORS_DIR"/*.json; do
    build="$(anchor_value "$file" steam_build)"
    if [[ "$build" == "$1" ]]; then
      printf '%s\n' "$file"
      return 0
    fi
  done
}

# write_candidate <build> <uuid> <file>: the reference with the new build label and UUID, everything else unchanged.
write_candidate() {
  local build uuid
  sed -E -e "s/^([[:space:]]*\"steam_build\": \")[^\"]*\"/\\1$1\"/" \
    -e "s/^([[:space:]]*\"steamclient_uuid\": \")[^\"]*\"/\\1$2\"/" "$REFERENCE" >"$3"
  build="$(anchor_value "$3" steam_build)"
  uuid="$(anchor_value "$3" steamclient_uuid)"
  [[ "$build" == "$1" && "$uuid" == "$2" ]] || die "could not set the build and UUID in a copy of $REFERENCE"
}

# probe <build dir> <anchor file> <output file>: returns 1 when a feature is not found, listed in <output file> as
# "name: FAIL (reason)" lines; dies when the probe itself could not do its work.
probe() {
  local status=0
  make -s -C "$ROOT/components/enabler" probe >&2 || die "could not build anchor_probe"
  "$ROOT/build/enabler/anchor_probe" "$1/steamclient.dylib" "$2" "$1/steamui" >"$3" 2>"$3.err" || status=$?
  cat "$3.err" >&2
  [[ "$status" != 0 ]] || return 0
  if [[ "$status" != 1 ]] || ! grep -q ': FAIL (' "$3" || grep -q '^error:' "$3.err"; then
    cat "$3" >&2
    die "anchor_probe failed (status $status)"
  fi
  return 1
}

# record_result <build> <channels> <kind: pr|issue> <uuid> <probe output>: adds the verdict on a build to
# $OUT/$RESULTS. That file is all a check hands to publish().
record_result() {
  jq --arg build "$1" --arg channels "$2" --arg kind "$3" --arg uuid "$4" --rawfile probe "$5" \
    --argjson max "$MAX_PROBE_CHARS" \
    '. + [{build: $build, channels: $channels, kind: $kind, uuid: $uuid, probe: $probe[0:$max]}]' \
    "$OUT/$RESULTS" >"$WORK/$RESULTS"
  mv "$WORK/$RESULTS" "$OUT/$RESULTS"
}

# read_results <dir>: checks the results of <dir> and leaves them in $WORK/$RESULTS. They come from a job that reads
# Valve's binaries, so they are untrusted: anything but the expected shape fails, and the probe's text, the only free
# one, keeps printable characters and nothing that ends its code block or forges the script's marker.
read_results() {
  local file="$1/$RESULTS"
  [[ -f "$file" && ! -L "$file" && "$(wc -c <"$file")" -le "$MAX_RESULTS_BYTES" ]] || die "no usable $RESULTS in $1"
  jq -es --argjson max "$MAX_PROBE_CHARS" '
    if length == 1 and (.[0] | type == "array" and length <= 2 and all(.[];
      type == "object" and keys == ["build", "channels", "kind", "probe", "uuid"] and all(.[]; type == "string")
      and (.build | test("\\A[1-9][0-9]{0,11}\\z"))
      and (.channels | IN("stable", "beta", "stable, beta"))
      and (.kind | IN("pr", "issue"))
      and (.uuid | test("\\A[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}\\z"))
      and (.probe | length <= $max)))
    then .[0] | map(.probe |= (gsub("[^\n -~]"; "") | gsub("`"; "\u0027") | gsub("<!"; "< !")))
    else false end' "$file" >"$WORK/$RESULTS" || die "$file is not the results of a check"
}

# result_value <index> <key>
result_value() { jq -r ".[$1].$2" "$WORK/$RESULTS"; }

# compose <index> <dir>: the title, the body and, for a pull request, the anchor file of a result, all made here from
# this checkout's reference and the result's checked values.
compose() {
  local dir="$2" build channels kind uuid output="$2/probe.txt"
  build="$(result_value "$1" build)"
  channels="$(result_value "$1" channels)"
  kind="$(result_value "$1" kind)"
  uuid="$(result_value "$1" uuid)"
  mkdir -p "$dir"
  result_value "$1" probe >"$output"
  if [[ "$kind" == pr ]]; then
    [[ "$build" -gt "$REFERENCE_BUILD" ]] || die "build $build is not newer than the reference: no pull request for it"
    write_candidate "$build" "$uuid" "$dir/$build.json"
    echo "fix(enabler): replace the anchor file for Steam build $build" >"$dir/title"
  else
    echo "Steam client $build: the enabler does not find everything it needs" >"$dir/title"
  fi
  {
    echo "<!-- gluon-steam-build: $build -->"
    echo "Valve publishes macOS Steam client build \`$build\` (channel: $channels). It was checked with the values of"
    echo "\`$(basename "$REFERENCE")\` by \`scripts/check-steam-client.sh\`."
    echo
    echo "**Nobody has opened a game, or Steam itself, on this build with these values.**"
    echo
    if [[ "$kind" == pr ]]; then
      echo "\`anchor_probe\` found everything it can check. This pull request replaces the anchor file: it adds"
      echo "\`$build.json\`, which differs from \`$(basename "$REFERENCE")\` only in \`steam_build\` and"
      echo "\`steamclient_uuid\`, and removes every anchor file of an older build."
    else
      echo "Not found:"
      echo
      awk '/: FAIL \(/ { printf "- `%s`\n", $0 }' "$output"
    fi
    echo
    echo "Follow [anchor-maintenance.md](../blob/main/.agents/skills/steam-enabler/references/anchor-maintenance.md):"
    echo
    if [[ "$kind" == pr ]]; then
      echo "- [ ] Merge only one open anchor pull request, the one of the newest build, and close the others: the anchors"
      echo "  folder holds one file (step 2)."
    else
      echo "- [ ] Step 4: fix what is not found."
    fi
    echo "- [ ] Step 5: confirm the values the probe cannot verify, listed below under \"Not verifiable by the probe\""
    echo "  and \"not verifiable\"."
    echo "- [ ] Step 6: run the tests and try the build in Steam."
    if [[ "$kind" == pr ]]; then
      echo
      echo "GitHub holds the CI runs of this pull request until someone selects **Approve workflows to run**."
    fi
    echo
    echo '```text'
    cat "$output"
    echo '```'
  } >"$dir/body.md"
}

# check_build <build> <channels> <values file>
check_build() {
  local build="$1" channels="$2" values="$3" dir uuid package found=1
  dir="$WORK/$build"
  mkdir -p "$dir"
  for package in $PACKAGES; do fetch_package "$values" "$package" "$dir/$package.zip"; done
  extract_member "$dir/bins_client_osx.zip" steamclient.dylib "$dir/steamclient.dylib"
  extract_member "$dir/bins_osx.zip" steamservice.dylib "$dir/steamservice.dylib"
  verify_signature "$dir/steamclient.dylib"
  verify_signature "$dir/steamservice.dylib"
  extract_scripts "$dir/steamui_websrc_all.zip" "$dir"

  uuid="$(dwarfdump --uuid "$dir/steamclient.dylib" | awk '/\(arm64\)/ { print $2 }')"
  [[ "$uuid" =~ ^[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}$ ]] || die "no arm64 UUID in steamclient.dylib"
  write_candidate "$build" "$uuid" "$dir/$build.json"
  probe "$dir" "$dir/$build.json" "$dir/probe.txt" || found=0

  if [[ "$found" == 0 ]]; then
    record_result "$build" "$channels" issue "$uuid" "$dir/probe.txt"
    summary "Build $build ($channels): something is missing; an issue to open."
  elif [[ "$build" -gt "$REFERENCE_BUILD" ]]; then
    record_result "$build" "$channels" pr "$uuid" "$dir/probe.txt"
    summary "Build $build ($channels): everything is found; a pull request to open."
  else
    # The enabler uses the newest anchor file only, so one for an older build would never be read.
    summary "Build $build ($channels): everything is found and it is older than the reference; nothing to open."
  fi
}

check() {
  local channel build builds="" other channels known
  find_reference
  echo '[]' >"$OUT/$RESULTS"
  summary "Newest reference: build $REFERENCE_BUILD ($(basename "$REFERENCE"))."
  for channel in $CHANNELS; do
    fetch_manifest "$channel"
    build="$(manifest_value "$WORK/$channel.values" osx/version '^[0-9]+$')"
    echo "$build" >"$WORK/$channel.build"
    summary "Steam $channel: build $build."
    [[ " $builds " == *" $build "* ]] || builds="$builds $build"
  done
  for build in $builds; do
    channels=""
    for other in $CHANNELS; do
      [[ "$(cat "$WORK/$other.build")" != "$build" ]] || channels="${channels:+$channels, }$other"
    done
    known="$(anchor_of_build "$build")"
    if [[ -n "$known" ]]; then
      summary "Build $build ($channels) has its anchor file; nothing to do."
    else
      check_build "$build" "$channels" "$WORK/${channels%%,*}.values"
    fi
  done
}

# reported <build>: whether a pull request or issue, open or closed, was already opened for the build.
reported() {
  local bodies kind
  for kind in pr issue; do
    bodies="$(gh "$kind" list --label "$LABEL" --state all --limit 1000 --json body --jq '.[].body')" ||
      die "could not list the ${kind}s"
    [[ "$bodies" != *"<!-- gluon-steam-build: $1 -->"* ]] || return 0
  done
  return 1
}

# open_pull_request <report dir> <build>: a branch with one commit that replaces the anchor file, made through the API,
# so the checkout and its git credentials are not used.
open_pull_request() {
  local dir="$1" build="$2" repo base head branch title name names older=()
  repo="$(gh repo view --json nameWithOwner --jq .nameWithOwner)"
  base="$(gh repo view --json defaultBranchRef --jq .defaultBranchRef.name)"
  head="$(gh api "repos/$repo/git/ref/heads/$base" --jq .object.sha)"
  branch="steam-client/$build"
  title="$(cat "$dir/title")"
  # A branch without its pull request is left over from a run that failed in between; it starts again from base.
  if gh api "repos/$repo/git/ref/heads/$branch" >/dev/null 2>&1; then
    gh api --method PATCH "repos/$repo/git/refs/heads/$branch" -f sha="$head" -F force=true >/dev/null
  else
    gh api --method POST "repos/$repo/git/refs" -f ref="refs/heads/$branch" -f sha="$head" >/dev/null
  fi
  # The anchor files the commit removes are those of the branch it starts from.
  names="$(gh api "repos/$repo/contents/$ANCHORS_PATH?ref=$head" --jq '.[].name')" ||
    die "could not list $ANCHORS_PATH on $base"
  for name in $names; do
    if [[ "$name" =~ ^([0-9]+)\.json$ && "${BASH_REMATCH[1]}" -lt "$build" ]]; then
      older+=("$ANCHORS_PATH/$name")
    fi
  done
  base64 -i "$dir/$build.json" | tr -d '\n' >"$dir/content.base64"
  jq -n --arg repo "$repo" --arg branch "$branch" --arg head "$head" --arg title "$title" \
    --arg path "$ANCHORS_PATH/$build.json" --rawfile contents "$dir/content.base64" '{
      query: "mutation($input: CreateCommitOnBranchInput!) { createCommitOnBranch(input: $input) { commit { oid } } }",
      variables: {input: {
        branch: {repositoryNameWithOwner: $repo, branchName: $branch},
        expectedHeadOid: $head,
        message: {headline: $title},
        fileChanges: {additions: [{path: $path, contents: $contents}], deletions: [$ARGS.positional[] | {path: .}]}
      }}
    }' --args ${older[@]+"${older[@]}"} >"$dir/commit.json"
  gh api graphql --input "$dir/commit.json" >/dev/null || die "could not commit to $branch"
  gh pr create --repo "$repo" --base "$base" --head "$branch" --label "$LABEL" --title "$title" \
    --body-file "$dir/body.md" ||
    die "could not open the pull request (anchor-maintenance.md, \"Automatic check\")"
}

# publish <results dir>
publish() {
  local index count dir build kind
  require_tool gh
  find_reference
  read_results "$1"
  count="$(jq length "$WORK/$RESULTS")"
  for ((index = 0; index < count; index++)); do
    build="$(result_value "$index" build)"
    kind="$(result_value "$index" kind)"
    gh label create "$LABEL" --force --color 1b2838 --description "A new Steam client build" >/dev/null
    if reported "$build"; then
      summary "Build $build already has a pull request or an issue; nothing opened."
      continue
    fi
    if [[ -n "$(anchor_of_build "$build")" ]]; then
      summary "Build $build has its anchor file; nothing to do."
      continue
    fi
    dir="$WORK/publish/$build"
    compose "$index" "$dir"
    if [[ "$kind" == pr ]]; then
      open_pull_request "$dir" "$build"
      summary "Opened the pull request of build $build."
    else
      gh issue create --label "$LABEL" --title "$(cat "$dir/title")" --body-file "$dir/body.md"
      summary "Opened the issue of build $build."
    fi
  done
}

# print_results <results dir>: what publish() would open.
print_results() {
  local index count dir
  read_results "$1"
  count="$(jq length "$WORK/$RESULTS")"
  for ((index = 0; index < count; index++)); do
    dir="$WORK/print/$index"
    compose "$index" "$dir"
    printf '\n----- would open: %s -----\n%s\n\n' "$(result_value "$index" kind)" "$(cat "$dir/title")"
    cat "$dir/body.md"
  done
}

main() {
  local dry_run=0 publish_dir=""
  # stdout is the result; progress goes to stderr.
  LOG_TO_STDERR=1
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --dry-run) dry_run=1 ;;
      --out | --anchors-dir | --publish)
        [[ $# -ge 2 ]] || bad_usage "$1 needs a directory"
        case "$1" in
          --out) OUT="$2" ;;
          --anchors-dir) ANCHORS_DIR="$2" ;;
          --publish) publish_dir="$2" ;;
        esac
        shift
        ;;
      -h | --help) usage; exit 0 ;;
      *) unknown_argument "$1" ;;
    esac
    shift
  done
  [[ -z "$publish_dir" || ("$dry_run" == 0 && -z "$OUT") ]] || bad_usage "--publish takes no other option"
  require_tool jq
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/gluon-steam-client.XXXXXX")"
  trap 'rm -rf "${WORK:?}"' EXIT
  if [[ -n "$publish_dir" ]]; then
    publish "$publish_dir"
    return
  fi
  [[ -n "$OUT" ]] || OUT="$WORK/reports"
  mkdir -p "$OUT"
  [[ -z "$(ls -A "$OUT")" ]] || die "$OUT is not empty"
  check
  if [[ "$dry_run" == 1 ]]; then
    print_results "$OUT"
  else
    publish "$OUT"
  fi
}

main "$@"
