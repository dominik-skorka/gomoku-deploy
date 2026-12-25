#!/usr/bin/env bash
# Tests known-vulnerabilities.sh: the rule with made-up results, then the real
# scanner with a lock file that names an old package.
#
#   actions/known-vulnerabilities/test.sh
set -euo pipefail

script=$(cd "$(dirname "$0")" && pwd)/known-vulnerabilities.sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
mkdir bin
printf '# nothing\n' >none.toml
export EXCEPTIONS=$work/none.toml GITHUB_STEP_SUMMARY=$work/summary.md

passed=0
# expect STATUS TEXT NAME: the exit status of the script, and a part of what it says.
expect() {
  local status=0
  output=$("$script" 2>&1) || status=$?
  if [ "$status" != "$1" ] || [[ $output != *"$2"* ]]; then
    echo "FAILED: $3: expected $1 with '$2', got $status: $output" >&2
    exit 1
  fi
  passed=$((passed + 1))
  echo "ok    $3"
}

# In place of Docker: `run` answers with result.json and the status in `code`.
cat >bin/docker <<'FAKE'
#!/bin/sh
case $1 in
  run) cat "$WORK/result.json"; exit "$(cat "$WORK/code")" ;;
  image) [ "$3" != missing ] ;;
  pull) exit 1 ;;
esac
FAKE
chmod +x bin/docker
export WORK=$work
real=$PATH
PATH=$work/bin:$PATH

# result ECOSYSTEM SCORE FIXES: one package with one vulnerability; FIXES are
# ECOSYSTEM=VERSION, or ECOSYSTEM=VERSION=PACKAGE for the fix of another one.
result() {
  echo 1 >code
  jq --null-input --arg ecosystem "$1" --arg score "$2" --arg fixes "$3" '
    {results: [{source: {path: "/source/uv.lock"}, packages: [{
      package: {name: "thing", version: "1.0", ecosystem: $ecosystem},
      groups: [{ids: ["TEST-1"], max_severity: $score}],
      vulnerabilities: [{id: "TEST-1", affected:
        ([{package: {name: "thing", ecosystem: $ecosystem}, ranges: [{events: [{introduced: "0"}]}]}] +
         [$fixes | split(" ")[] | split("=") | {package: {name: (.[2] // "thing"), ecosystem: .[0]},
           ranges: [{events: [{introduced: "0"}, {fixed: .[1]}]}]}])}]
    }]}]}' >result.json
}

export IMAGE=some-image
result Debian:13 7.0 "Debian:13=1.1"; expect 1 "1 to repair" "an image: serious, with a fix"
[[ $(<summary.md) == *'**yes**'*TEST-1*thing\ 1.0*1.1* ]] || { echo "FAILED: the summary: $(<summary.md)" >&2 && exit 1; }
result Debian:13 9.8 ""; expect 0 "listed  TEST-1  9.8" "an image: serious, without a fix"
result Debian:13 9.8 "Debian:12=1.1"; expect 0 "fixed in: -" "an image: fixed only in another release of the system"
result Debian:13 6.9 "Debian:13=1.1"; expect 0 "listed  TEST-1  6.9" "an image: not serious"
result Go "" "Go=1.1"; expect 0 "listed  TEST-1  none" "an image: without a score"
result Go 7.5 "Go=1.1"; expect 1 "1 to repair" "an image: a module of a program"
result Go 7.5 "Go=4.1=thing/v4"; expect 0 "fixed in: -" "an image: fixed only in a later major version, another module"
result Debian:13 7.5 "Debian:13=1.1=thing-13"; expect 0 "fixed in: -" "an image: only another package of the system is fixed"
# change FILTER: changes the made-up result.
change() { jq "$1" result.json >changed.json && mv changed.json result.json; }
result Go 7.5 "Go=1.1"
change '.results[0].packages[0] |= (.groups[0].ids = ["ALIAS-1", "TEST-1"]
  | .vulnerabilities = [{id: "ALIAS-1", affected: []}] + .vulnerabilities)'
expect 1 "repair  ALIAS-1" "an image: the fix is known under the second name"
result Go 7.5 "Go=1.1"
change '.results[0].packages += [.results[0].packages[0] | .package.version = "0.9" | .groups[0].max_severity = "3.0"]'
expect 1 "repair  TEST-1  7.5" "an image: two packages, the higher score counts"

echo '{"results": [{"packages": [{"package": {"name": "thing", "version": "1.0", "ecosystem": "Go"}}]}]}' >result.json
echo 0 >code; expect 0 "1 packages, 0 known vulnerabilities" "an image: nothing found"
echo 127 >code; expect 2 "the scanner ended with 127" "the scanner fails"
echo 0 >code
echo '{"results": []}' >result.json; expect 2 "found no package" "no packages"
: >result.json; expect 2 "found no package" "no result"
echo 'not JSON' >result.json; expect 2 "found no package" "an unreadable result"
IMAGE=missing expect 2 "there is no image" "an image that does not exist"

unset IMAGE
expect 2 "name LOCKFILES or an IMAGE" "nothing to scan"
export LOCKFILES=uv.lock
expect 2 "there is no file" "a lock file that does not exist"
cat >uv.lock <<'LOCK'
version = 1
requires-python = ">=3.14"

[[package]]
name = "jinja2"
version = "2.4.1"
source = { registry = "https://pypi.org/simple" }
LOCK
result PyPI 3.1 ""; expect 1 "1 to repair" "a lock file: every vulnerability"

# exception LINE...: one entry with these lines.
exception() { printf '[[IgnoredVulns]]\n' >some.toml && printf '%s\n' "$@" >>some.toml; }
export EXCEPTIONS=$work/some.toml
id='id = "TEST-1"' day='effectiveUntil = 2999-01-01' reason='reason = "why"'
exception "$id" "$reason"; expect 2 "an exception has" "an exception without a day"
exception "$id" "$day"; expect 2 "an exception has" "an exception without a reason"
exception "$id" "$day" "$reason" '[[PackageOverrides]]' 'ignore = true'; expect 2 "an exception has" "an exception for a package"

# The real scanner.  PYSEC-2014-8 is one of several in this version.
PATH=$real
EXCEPTIONS=$work/none.toml expect 1 "PYSEC-2014-8 " "the scanner finds an old package"
exception 'id = "PYSEC-2014-8"' "$day" "$reason"; expect 1 "to repair" "the scanner with an exception"
[[ $output != *"PYSEC-2014-8 "* ]] || { echo "FAILED: the exception has no effect: $output" >&2 && exit 1; }
exception 'id = "PYSEC-2014-8"' 'effectiveUntil = 2020-01-01' "$reason"; expect 1 "PYSEC-2014-8 " "an exception that has expired"
mkdir other && printf "lockfileVersion: '9.0'\n" >other/pnpm-lock.yaml
EXCEPTIONS=$work/none.toml LOCKFILES="uv.lock other/pnpm-lock.yaml" expect 2 "no package in other/pnpm-lock.yaml" \
  "one of two lock files without packages"
echo 'not a lock file' >uv.lock; expect 2 "the scanner ended with" "a broken lock file"
unset EXCEPTIONS
echo 'not a lock file' >uv.lock; expect 2 "the scanner ended with" "the exceptions of this repository are complete"

echo "ok $passed tests"
