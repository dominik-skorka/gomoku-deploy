#!/usr/bin/env bash
# Looks for known vulnerabilities (https://osv.dev) in lock files or an image.
#
#   LOCKFILES="uv.lock" known-vulnerabilities.sh
#   IMAGE=gomoku-edge:local known-vulnerabilities.sh
#
# Lock files fail for every vulnerability.  An image fails only for a serious
# one (CVSS 7 or more) with a fix for its release of the system: many have no
# fix for months, and a check that is always red is soon ignored.  The others
# are listed.  Exceptions are in osv-scanner.toml, next to this file.
#
# Exits with 1 when something has to be repaired, with 2 when the scan did not
# work.  Needs Docker and jq.
set -euo pipefail

# v2.8.1
scanner=${OSV_SCANNER_IMAGE:-ghcr.io/google/osv-scanner@sha256:d643fe87a1690564aad3675d994a2b602b03ac8284f54ee832b2222d0c0c2612}
exceptions=${EXCEPTIONS:-$(cd "$(dirname "$0")" && pwd)/osv-scanner.toml}
serious=7

broken() {
  echo "FAILED: $1" >&2
  exit 2
}

[ -n "${LOCKFILES:-}" ] || [ -n "${IMAGE:-}" ] || broken "name LOCKFILES or an IMAGE"
[ -z "${LOCKFILES:-}" ] || [ -z "${IMAGE:-}" ] || broken "name LOCKFILES or an IMAGE, not both"

# The scanner would accept an exception for ever, and one for a whole package.
awk '
  function check() { if (entry && !(id && day && reason)) { print "entry " entry; bad = 1 } }
  /^[ \t]*(#|$)/ { next }
  /^\[\[IgnoredVulns\]\][ \t]*$/ { check(); entry++; id = day = reason = 0; next }
  entry && /^id = "[^"]+"[ \t]*$/ { id = 1; next }
  entry && /^effectiveUntil = [0-9]{4}-[0-9]{2}-[0-9]{2}[ \t]*$/ { day = 1; next }
  entry && /^reason = "[^"]+"[ \t]*$/ { reason = 1; next }
  { print "line " NR ": " $0; bad = 1 }
  END { check(); exit bad }
' "$exceptions" || broken "$exceptions: an exception has an id, effectiveUntil and a reason, nothing else"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/tmp"
cp "$exceptions" "$work/osv-scanner.toml"

# scan OPTIONS... -- ARGUMENTS...: runs the scanner without rights or the Docker socket.
scan() {
  local options=() status=0
  while [ "$1" != -- ]; do options+=("$1") && shift; done
  shift
  docker run --rm --user "$(id -u):$(id -g)" --read-only --cap-drop ALL --security-opt no-new-privileges \
    --env HOME=/work/tmp --env TMPDIR=/work/tmp --volume "$work:/work" "${options[@]}" "$scanner" \
    scan "$@" --config /work/osv-scanner.toml --all-packages --format json \
    >"$work/result.json" 2>"$work/log" || status=$?
  # 1: it found something.
  if [ "$status" -gt 1 ]; then
    cat "$work/log" >&2
    broken "the scanner ended with $status"
  fi
}

if [ -n "${IMAGE:-}" ]; then
  target=$IMAGE rule=image
  docker image inspect "$IMAGE" >/dev/null 2>&1 || docker pull --quiet "$IMAGE" >/dev/null || broken "there is no image $IMAGE"
  docker save --output "$work/image.tar" "$IMAGE"
  scan -- image --archive /work/image.tar
else
  target=$LOCKFILES rule=lockfiles files=()
  for file in $LOCKFILES; do
    [ -f "$file" ] || broken "there is no file $file"
    files+=(--lockfile "/source/$file")
  done
  scan --volume "$PWD:/source:ro" -- source "${files[@]}"
fi

packages=$(jq '[.results[].packages[]] | length' "$work/result.json" 2>/dev/null) || packages=0
if [ "${packages:-0}" = 0 ]; then
  cat "$work/log" >&2
  broken "the scanner found no package in $target"
fi
for file in ${LOCKFILES:-}; do
  jq --exit-status --arg file "/source/$file" 'any(.results[]; .source.path == $file and .packages != [])' \
    "$work/result.json" >/dev/null || broken "the scanner found no package in $file"
done

# One entry for each vulnerability; several packages may come from one source.
jq --arg rule "$rule" --argjson serious "$serious" '
  # The database also names the fixes of other releases of Debian or Alpine
  # ("Debian:12"), and of other packages (gcc-13, a later major version in Go).
  # The name of a system package is that of its source, here and there.
  def fixes($package):
    [.affected[]? | select(.package.ecosystem == $package.ecosystem and .package.name == $package.name)
      | .ranges[]?.events[]?.fixed // empty];
  [.results[].packages[] | .package as $package | .vulnerabilities as $all | .groups[]?
    | .ids as $ids
    | {id: $ids[0], package: $package.name, version: $package.version,
       score: ((.max_severity // "") | tonumber? // null),
       fixed: ([$all[] | select(.id as $id | $ids | index($id)) | fixes($package)[]] | unique)}]
  | group_by(.id)
  | map({id: .[0].id, packages: (map("\(.package) \(.version)") | unique | join(", ")),
         score: (map(.score) | max), fixed: (map(.fixed[]) | unique)})
  | map(. + {fails: ($rule == "lockfiles" or ((.score // 0) >= $serious and .fixed != []))})
  | sort_by([.fails, .score // 0]) | reverse
' "$work/result.json" >"$work/findings.json" || broken "the result of the scanner cannot be read"

count() { jq "[.[] | select($1)] | length" "$work/findings.json"; }
failing=$(count .fails)
status="ok"
[ "$failing" = 0 ] || status="FAILED"
line="$status: $target: $packages packages, $(count true) known vulnerabilities, $failing to repair"

{
  echo "### $line"
  if [ "$(count true)" != 0 ]; then
    printf '\n| To repair | Vulnerability | Score | Package | Fixed in |\n|---|---|---|---|---|\n'
    jq --raw-output '.[] | "| \(if .fails then "**yes**" else "" end) | [\(.id)](https://osv.dev/vulnerability/\(.id)) | \(.score // "none") | \(.packages) | \(.fixed | join(", ")) |"' \
      "$work/findings.json"
  fi
  echo
} >>"${GITHUB_STEP_SUMMARY:-/dev/null}"

jq --raw-output '.[] | [if .fails then "repair" else "listed" end, .id, .score // "none", .packages, "fixed in: " + (if .fixed == [] then "-" else .fixed | join(", ") end)] | join("  ")' \
  "$work/findings.json"
echo "$line"
[ "$failing" = 0 ]
