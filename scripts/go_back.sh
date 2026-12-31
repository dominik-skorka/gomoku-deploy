#!/usr/bin/env bash
# Brings a version to a host with the scripts of that version, because
# scripts/deploy.sh of this checkout does not know its services or addresses:
# the way back over a change of these.
#
#   scripts/go_back.sh HOST VERSION
#
# Takes everything from the tag of the version but the script of the host,
# which may be newer.  Needs git and what scripts/deploy.sh needs.
set -euo pipefail
cd "$(dirname "$0")/.."

fail() {
  echo "FAILED: $1" >&2
  exit 1
}
[[ $# = 2 && $1 =~ ^[a-z0-9-]+$ && $2 =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[a-zA-Z0-9.]+)?$ ]] || fail "usage: scripts/go_back.sh HOST VERSION, such as runner 0.6.0"
[ -x "deploy/hosts/$1.sh" ] || fail "there is no host $1 in deploy/hosts"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
git fetch --quiet --depth 1 --no-tags origin "refs/tags/v$2" || fail "the tag v$2 cannot be fetched"
git archive FETCH_HEAD | tar --extract --directory "$work"
[ -x "$work/scripts/deploy.sh" ] || fail "v$2 has no scripts/deploy.sh"
cp "deploy/hosts/$1.sh" "$work/deploy/hosts/"
echo "      with the scripts of v$2"
"$work/scripts/deploy.sh" "$1" "$2"
