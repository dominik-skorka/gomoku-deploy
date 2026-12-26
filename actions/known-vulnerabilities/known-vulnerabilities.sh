#!/usr/bin/env bash
# Looks for known vulnerabilities in lock files or an image: in the database OSV
# (https://osv.dev), and in the advisories that the authors of the packages
# publish on GitHub (authors.py), because OSV gets those days or weeks later.
# gaps.py adds the ratings that OSV lacks, and the Python in an image with its
# OpenSSL and SQLite.
#
#   LOCKFILES="uv.lock" known-vulnerabilities.sh
#   IMAGE=gomoku-edge:local known-vulnerabilities.sh
#
# Lock files fail for every vulnerability.  An image fails only for a serious
# one (CVSS 7 or more) with a fix for its release of the system: many have no
# fix for months, and a check that is always red is soon ignored.  One with a fix
# that nobody has rated fails too: somebody has to look at it.  The others are
# listed.  Exceptions are in osv-scanner.toml, next to this file.
#
# Exits with 1 when something has to be repaired, with 2 when the scan did not
# work.  Needs Docker, jq and Python.  GITHUB_TOKEN is optional, see authors.py.
set -euo pipefail

# v2.8.1
scanner=${OSV_SCANNER_IMAGE:-ghcr.io/google/osv-scanner@sha256:d643fe87a1690564aad3675d994a2b602b03ac8284f54ee832b2222d0c0c2612}
here=$(cd "$(dirname "$0")" && pwd)
exceptions=${EXCEPTIONS:-$here/osv-scanner.toml}
serious=7
export PYTHONDONTWRITEBYTECODE=1

broken() {
  echo "FAILED: $1" >&2
  exit 2
}

[ -n "${LOCKFILES:-}" ] || [ -n "${IMAGE:-}" ] || broken "name LOCKFILES or an IMAGE"
[ -z "${LOCKFILES:-}" ] || [ -z "${IMAGE:-}" ] || broken "name LOCKFILES or an IMAGE, not both"

# The scanner would accept an exception for ever, and one for a whole package.
# Prints the exceptions of today, one id in a line.
excepted=$(awk -v today="$(date -u +%F)" '
  function check() {
    if (entry && !(id && day && reason)) { print "entry " entry >"/dev/stderr"; bad = 1 }
    if (id && day > today) print id
  }
  /^[ \t]*(#|$)/ { next }
  /^\[\[IgnoredVulns\]\][ \t]*$/ { check(); entry++; id = day = reason = ""; next }
  entry && /^id = "[^"]+"[ \t]*$/ { split($0, part, "\""); id = part[2]; next }
  entry && /^effectiveUntil = [0-9]{4}-[0-9]{2}-[0-9]{2}[ \t]*$/ { day = $3; next }
  entry && /^reason = "[^"]+"[ \t]*$/ { reason = 1; next }
  { print "line " NR ": " $0 >"/dev/stderr"; bad = 1 }
  END { check(); exit bad }
' "$exceptions") || broken "$exceptions: an exception has an id, effectiveUntil and a reason, nothing else"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/tmp"
# The scanner would leave out what is excepted, and the authors' advisories would
# bring it back under another id.  So the exceptions come after both.
: >"$work/none.toml"

# scan OPTIONS... -- ARGUMENTS...: runs the scanner without rights or the Docker socket.
scan() {
  local options=() status=0
  while [ "$1" != -- ]; do options+=("$1") && shift; done
  shift
  docker run --rm --user "$(id -u):$(id -g)" --read-only --cap-drop ALL --security-opt no-new-privileges \
    --env HOME=/work/tmp --env TMPDIR=/work/tmp --volume "$work:/work" "${options[@]}" "$scanner" \
    scan "$@" --config /work/none.toml --all-packages --format json \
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

"$here/authors.py" "$work/result.json" >"$work/authors.json" ||
  broken "the advisories of the packages' authors cannot be read"

# An image with packages of Python has an interpreter.  Only it knows its version
# and those of the libraries inside it.
programs=()
if [ "$rule" = image ] && jq --exit-status 'any(.results[].packages[]; .package.ecosystem == "PyPI")' "$work/result.json" >/dev/null; then
  versions=$(timeout 60 docker run --rm --network none --read-only --cap-drop ALL --security-opt no-new-privileges \
    --entrypoint python "$IMAGE" -I -c '
import platform, sqlite3, ssl
print("Python", platform.python_version())
print(*ssl.OPENSSL_VERSION.split()[:2])
print("SQLite", sqlite3.sqlite_version)') ||
    broken "the versions of Python and its libraries in $target cannot be read"
  number='([0-9]+\.[0-9]+\.[0-9a-z]+)'
  [[ ${versions//$'\n'/ } =~ ^Python\ $number\ OpenSSL\ $number\ SQLite\ $number$ ]] ||
    broken "the versions of Python and its libraries in $target cannot be read: $versions"
  programs=("python=${BASH_REMATCH[1]}" "openssl=${BASH_REMATCH[2]}" "sqlite=${BASH_REMATCH[3]}")
  versions="Python in the image: ${BASH_REMATCH[1]}, with OpenSSL ${BASH_REMATCH[2]} and SQLite ${BASH_REMATCH[3]}"
fi
"$here/gaps.py" "$work/result.json" "$work/authors.json" "${programs[@]}" >"$work/gaps.json" ||
  broken "the ratings or the vulnerabilities of Python and its libraries cannot be read"

# One entry for each vulnerability; several packages may come from one source.
jq --arg rule "$rule" --argjson serious "$serious" --arg excepted "$excepted" \
  --slurpfile authors "$work/authors.json" --slurpfile gaps "$work/gaps.json" '
  # The database also names the fixes of other releases of Debian or Alpine
  # ("Debian:12"), and of other packages (gcc-13, a later major version in Go).
  # The name of a system package is that of its source, here and there.
  def fixes($package):
    [.affected[]? | select(.package.ecosystem == $package.ecosystem and .package.name == $package.name)
      | .ranges[]?.events[]?.fixed // empty];
  ($excepted | split("\n")) as $excepted
  | [.results[].packages[] | .package as $package | .vulnerabilities as $all | .groups[]?
    | .ids as $ids
    | {id: $ids[0], aliases: ($ids + (.aliases // [])), package: $package.name, version: $package.version,
       score: ((.max_severity // "") | tonumber? // null), severity: null,
       rating: ($gaps[0].ratings[$ids[0]] // {}),
       fixed: ([$all[] | select(.id as $id | $ids | index($id)) | fixes($package)[]] | unique),
       source: "OSV", url: "https://osv.dev/vulnerability/\($ids[0])"}
    | .score //= .rating.score | .severity = .rating.severity]
  | . + $authors[0].findings + $gaps[0].findings
  # Before joining: one entry of OSV may tie two vulnerabilities together.
  | map(select([.id, .aliases[]] - $excepted == [.id, .aliases[]]))
  # There may be a word instead of a score, or nothing.
  | map(.serious = (if .score then .score >= $serious else (.severity | IN("low", "medium") | not) end))
  # Together what shares a number; the ones of OSV come first.
  | reduce .[] as $finding ([];
      ([$finding.id, $finding.aliases[]] | unique) as $numbers
      | map(select(any(.[]; [.id, .aliases[]] - $numbers != [.id, .aliases[]]))) as $same
      | . - $same + [($same | add // []) + [$finding]])
  | map({id: .[0].id, source: (map(.source) | unique | join(", ")), url: .[0].url,
         severity: (map(.severity // empty) | first // null),
         serious: any(.[]; .serious),
         packages: (map("\(.package) \(.version)") | unique | join(", ")),
         score: (map(.score) | max), fixed: (map(.fixed[]) | unique)})
  | map(.score = (.score // .severity // "no score"))
  | map(. + {fails: ($rule == "lockfiles" or (.serious and .fixed != []))})
  | sort_by([.fails, .serious, (.score | numbers) // 0]) | reverse
' "$work/result.json" >"$work/findings.json" || broken "the result of the scanner cannot be read"

count() { jq "[.[] | select($1)] | length" "$work/findings.json"; }
failing=$(count .fails)
unchecked=$(jq '.unchecked | length' "$work/authors.json")
status="ok"
[ "$failing" = 0 ] || status="FAILED"
line="$status: $target: $packages packages, $(count true) known vulnerabilities, $failing to repair"

{
  echo "### $line"
  if [ "$(count true)" != 0 ]; then
    printf '\n| To repair | Vulnerability | Source | Score | Package | Fixed in |\n|---|---|---|---|---|---|\n'
    jq --raw-output '.[] | "| \(if .fails then "**yes**" else "" end) | [\(.id)](\(.url)) | \(.source) | \(.score) | \(.packages) | \(.fixed | join(", ")) |"' \
      "$work/findings.json"
  fi
  [ "${#programs[@]}" = 0 ] || printf '\n%s\n' "$versions"
  if [ "$unchecked" != 0 ]; then
    printf '\nLooked up only in OSV, because no repository on GitHub is known (%s): %s\n' "$unchecked" \
      "$(jq --raw-output '.unchecked | join(", ")' "$work/authors.json")"
  fi
  echo
} >>"${GITHUB_STEP_SUMMARY:-/dev/null}"

jq --raw-output '.[] | [if .fails then "repair" else "listed" end, .id, .score, .packages, "source: \(.source)", "fixed in: " + (if .fixed == [] then "-" else .fixed | join(", ") end)] | join("  ")' \
  "$work/findings.json"
[ "${#programs[@]}" = 0 ] || echo "$versions"
[ "$unchecked" = 0 ] || jq --raw-output '"only in OSV: " + (.unchecked | join(", "))' "$work/authors.json"
echo "$line"
[ "$failing" = 0 ]
