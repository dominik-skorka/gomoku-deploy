#!/usr/bin/env bash
# Tests deploy.sh with the stand-in for a host (deploy/hosts/runner.sh):
# deploys one version, a newer one, the first again, and versions that cannot
# work.  These versions are made here, with a registry in a container for the
# edge and a directory for the releases.  Then it goes from the published 0.6.0,
# which has a Python server too, to a version without it, and back.
#
#   scripts/test_deploy.sh [OLDER NEWER]
#
# OLDER and NEWER are manifests whose components the two versions have, unless
# given those of v0.1.0-beta.1 and of config/release.json.  Ends with nothing
# of the stand-in left.
set -euo pipefail
cd "$(dirname "$0")/.."

fail() {
  echo "FAILED: $1" >&2
  exit 1
}
! docker network inspect gomoku-runner >/dev/null 2>&1 ||
  fail "the stand-in runs already: deploy/hosts/runner.sh remove"
work=$(mktemp -d)
registry=$(docker run --detach --publish 127.0.0.1::5000 registry:2)
finish() {
  deploy/hosts/runner.sh remove
  docker rm --force --volumes "$registry" >/dev/null
  docker images --quiet --filter label=gomoku.test=deploy | sort -u | xargs --no-run-if-empty docker rmi --force >/dev/null
  rm -rf "$work"
}
trap finish EXIT
port=$(docker port "$registry" 5000/tcp | cut -d : -f 2)
curl --silent --fail --output /dev/null --retry 20 --retry-delay 1 --retry-all-errors "http://localhost:$port/v2/"
export GOMOKU_TEST_REGISTRY=localhost:$port/owner GOMOKU_TEST_RELEASES=file://$work/releases

older=${1:-$work/older.json} newer=${2:-config/release.json}
[ -n "${1:-}" ] || curl --silent --show-error --fail --location --retry 3 --output "$older" \
  https://github.com/dominik-skorka/gomoku-deploy/releases/download/v0.1.0-beta.1/release.json

# release VERSION MANIFEST [CHANGE]: the release, its manifest changed by jq,
# without the Python server that older ones have.
release() {
  mkdir -p "$work/releases/v$1"
  jq --arg version "$1" ".version = \$version | .date = \"2027-01-02\" | del(.components.gomoku) | ${3:-.}" "$2" >"$work/releases/v$1/release.json"
  # Each version has levels of its own.
  cp config/config.json "$work/releases/v$1/"
  jq --arg version "$1" '.test = $version' config/levels-v1.json >"$work/releases/v$1/levels-v1.json"
}
# edge VERSION [FILES]: its edge, with the files of the version FILES.
edge() {
  rm -rf "$work/context" && mkdir "$work/context"
  cp -R deploy config "$work/context"
  cp "$work/releases/v${2:-$1}"/* "$work/context/config"
  docker build --quiet --file deploy/edge/Dockerfile --label gomoku.test=deploy \
    --tag "$GOMOKU_TEST_REGISTRY/gomoku-edge:$1" "$work/context" >/dev/null
  docker push --quiet "$GOMOKU_TEST_REGISTRY/gomoku-edge:$1" >/dev/null
}
# A server that ends at once.
broken=$GOMOKU_TEST_REGISTRY/gomoku-broken
printf '%s\nCMD ["sh", "-c", "echo no server; exit 1"]\n' "$(grep '^FROM ' deploy/edge/Dockerfile)" |
  docker build --quiet --label gomoku.test=deploy --tag "$broken:broken" - >/dev/null
docker push --quiet "$broken:broken" >/dev/null
broken=$broken@sha256:$(docker buildx imagetools inspect --raw "$broken:broken" | sha256sum | cut -d ' ' -f 1)

release 0.1.0 "$older" && rm "$work/releases/v0.1.0/config.json"
release 0.2.0-beta.1 "$older" && edge 0.2.0-beta.1
release 0.2.0 "$newer" && edge 0.2.0
release 0.2.1 "$newer"
release 0.2.2 "$newer" ".components[\"gomoku-rs\"].image = \"$broken\"" && edge 0.2.2
release 0.2.3 "$newer" && edge 0.2.3 0.2.0
release 0.2.4 "$newer" ".components[\"gomoku-web\"].image = \"$broken\"" && edge 0.2.4
release 0.2.5 "$newer" ".components[\"gomoku-rs\"].revision = \"another\"" && edge 0.2.5
release 0.2.6-snapshot.20270102T1005 "$newer" && edge 0.2.6-snapshot.20270102T1005
release 0.2.6-nightly.20270102T2213 "$newer" && edge 0.2.6-nightly.20270102T2213
release 0.2.7 "$newer" && rm "$work/releases/v0.2.7/levels-v1.json"
jq '.levels = []' config/config.json >"$work/releases/v0.2.7/config.json"
release 0.2.8 "$newer" && rm "$work/releases/v0.2.8/levels-v1.json"

passed=0
# expect ok|fail VERSION TEXT...: the result of deploying it, and parts of what
# deploy.sh says.
expect() {
  local wanted=$1 version=$2 result=ok text
  shift 2
  scripts/deploy.sh runner "$version" >"$work/log" 2>&1 || result=fail
  [ "$result" = "$wanted" ] || fail "$name: $result, expected $wanted: $(cat "$work/log")"
  for text in "$@"; do
    grep --quiet --fixed-strings -- "$text" "$work/log" || fail "$name: does not say '$text': $(cat "$work/log")"
  done
  passed=$((passed + 1))
  echo "ok    $name"
}
shown() {
  local actual
  actual=$(curl --silent --cacert "${TMPDIR:-/tmp}/gomoku-runner.crt" https://localhost:18443/config/release.json | jq --raw-output .version)
  [ "$actual" = "$1" ] || fail "$name: the address shows '$actual', not $1"
}

name="a version that is not published"
expect fail 9.9.9 "v9.9.9 is not published"
name="a nightly version that is not published"
expect fail 9.9.9-nightly.20270102T2213 "v9.9.9-nightly.20270102T2213 is not published"
name="a snapshot version that is not published"
expect fail 9.9.9-snapshot.20270102T1005 "v9.9.9-snapshot.20270102T1005 is not published"
name="a version from before the hosted form"
expect fail 0.1.0 "its release has no config.json"
name="a version with the levels in config.json"
expect fail 0.2.7 "has other services, addresses or files" "scripts/go_back.sh runner 0.2.7"
name="a version without its levels"
expect fail 0.2.8 "its release has no levels-v1.json"
name="a version without an image of the edge"
expect fail 0.2.1 "v0.2.1 has no image of the edge"
docker network inspect gomoku-runner >/dev/null 2>&1 && fail "these changed the host"

name="the first deployment"
expect ok 0.2.0-beta.1 "shows no version, now api-rust web edge" "runs v0.2.0-beta.1"
shown 0.2.0-beta.1
name="a newer version: first the servers"
expect ok 0.2.0 "shows 0.2.0-beta.1, now api-rust web edge" "runs v0.2.0"
shown 0.2.0
name="back to the version before: first the page"
expect ok 0.2.0-beta.1 "shows 0.2.0, now edge web api-rust" "runs v0.2.0-beta.1"
shown 0.2.0-beta.1

name="a server that does not start"
expect fail 0.2.2 "api-rust does not start" "no server" "Changed to v0.2.2: nothing" "To go back: scripts/go_back.sh runner 0.2.0-beta.1"
name="the version before repairs it"
expect ok 0.2.0-beta.1 "runs v0.2.0-beta.1"
name="a page that does not start"
expect fail 0.2.4 "web does not start" "Changed to v0.2.4: api-rust."
name="back from there: first the page, although the address shows this version"
expect ok 0.2.0-beta.1 "shows 0.2.0-beta.1, now edge web api-rust" "runs v0.2.0-beta.1"
name="an address that keeps showing another version"
GOMOKU_DEPLOY_WAIT=10 expect fail 0.2.3 "does not show v0.2.3, but '0.2.0'" "Changed to v0.2.3: api-rust web edge"
name="a server that is not the one of the version"
GOMOKU_DEPLOY_WAIT=10 expect fail 0.2.5 "shows v0.2.5, but does not work" "expected 'gomoku-rs at another'"
name="a deployment after that"
expect ok 0.2.0 "runs v0.2.0"
shown 0.2.0

name="a snapshot version"
expect ok 0.2.6-snapshot.20270102T1005 "shows 0.2.0, now api-rust web edge"
shown 0.2.6-snapshot.20270102T1005
name="a later nightly version is newer than the snapshot: first the servers"
expect ok 0.2.6-nightly.20270102T2213 "shows 0.2.6-snapshot.20270102T1005, now api-rust web edge"
name="back to the snapshot before it: first the page"
expect ok 0.2.6-snapshot.20270102T1005 "shows 0.2.6-nightly.20270102T2213, now edge web api-rust"

# From here on a version as it was published, with its own registry.
published=0.6.0 newest=99.0.0
release "$newest" "$newer" && edge "$newest"
back() { env --unset=GOMOKU_TEST_REGISTRY --unset=GOMOKU_TEST_RELEASES scripts/go_back.sh "$@"; }
mkdir -p "$work/releases/v$published"
for file in release.json config.json; do
  curl --silent --show-error --fail --location --retry 3 --output "$work/releases/v$published/$file" \
    "https://github.com/dominik-skorka/gomoku-deploy/releases/download/v$published/$file"
done
# has_python yes|no: whether the stand-in runs the Python server.
has_python() {
  local actual=no
  [ -z "$(docker ps --all --quiet --filter 'name=^gomoku-runner-api$')" ] || actual=yes
  [ "$actual" = "$1" ] || fail "$name: a container of the Python server: $actual, expected $1"
}
name="a version with other services, by its own scripts"
back runner "$published" >"$work/log" 2>&1 || fail "$name: $(cat "$work/log")"
shown "$published" && has_python yes && passed=$((passed + 1)) && echo "ok    $name"
name="from there to a version without the Python server, which goes"
expect ok "$newest" "shows $published, now api-rust web edge" "runs v$newest"
shown "$newest" && has_python no
name="a version with other services is refused"
expect fail "$published" "has other services" "scripts/go_back.sh runner $published"
shown "$newest" && has_python no
name="back to it by its own scripts"
back runner "$published" >"$work/log" 2>&1 || fail "$name: $(cat "$work/log")"
shown "$published" && has_python yes && passed=$((passed + 1)) && echo "ok    $name"

echo "ok    $passed deployments"
