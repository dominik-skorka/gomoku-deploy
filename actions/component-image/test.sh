#!/usr/bin/env bash
# Tests component-image.sh with a registry in a container.
#
#   actions/component-image/test.sh
set -euo pipefail

script=$(cd "$(dirname "$0")" && pwd)/component-image.sh
work=$(mktemp -d)
registry=$(docker run --detach --publish 127.0.0.1::5000 registry:2)
server=
finish() {
  docker rm --force --volumes "$registry" >/dev/null
  [ -z "$server" ] || kill "$server"
  docker images --all --quiet --filter label=gomoku.test=component-image | sort -u |
    xargs --no-run-if-empty docker rmi --force >/dev/null
  rm -rf "$work"
}
trap finish EXIT
port=$(docker port "$registry" 5000/tcp | cut -d : -f 2)
curl --silent --fail --output /dev/null --retry 20 --retry-delay 1 --retry-all-errors "http://localhost:$port/v2/"

export IMAGE=localhost:$port/owner/component LOCAL=component-image-test DIRECTORY=$work/checked
export GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/main DEFAULT_BRANCH=main
A=$(printf 'a%.0s' {1..40}) B=$(printf 'b%.0s' {1..40})

# build COMMIT CONTENT: a checked image of the commit, as LOCAL.
build() {
  export GITHUB_SHA=$1
  rm -rf "$work/context" && mkdir "$work/context"
  echo "$2" >"$work/context/file"
  printf 'FROM scratch\nCOPY file /\n' |
    docker build --quiet --tag "$LOCAL" --label gomoku.test=component-image \
      --label "org.opencontainers.image.revision=$1" --file - "$work/context" >/dev/null
}
forget() { docker rmi --force "$LOCAL" "$IMAGE:sha-$GITHUB_SHA" >/dev/null 2>&1 || true; }
tags() { curl --silent "http://localhost:$port/v2/owner/component/tags/list" | jq --raw-output '.tags // [] | sort | join(" ")'; }
digest_of() { docker buildx imagetools inspect --format '{{.Manifest.Digest}}' "$IMAGE:$1"; }

passed=0
# expect ok|fail TEXT ARGUMENTS...: the result, and a part of what it says.
expect() {
  local wanted=$1 text=$2 result=ok
  shift 2
  output=$("$script" "$@" 2>&1) || result=fail
  if [ "$result" != "$wanted" ] || [[ $output != *"$text"* ]]; then
    echo "FAILED: $name: expected $wanted with '$text', got $result: $output" >&2
    exit 1
  fi
  passed=$((passed + 1))
  echo "ok    $name"
}
same() { [ "$1" = "$2" ] || { echo "FAILED: $name: '$1' is not '$2'" >&2; exit 1; }; }

build "$A" one
id=$(docker image inspect --format '{{.Id}}' "$LOCAL")
name="save: a pull request"
GITHUB_EVENT_NAME=pull_request GITHUB_REF=refs/pull/7/merge expect fail "only for a push" save
name="save: the image of another commit"
GITHUB_SHA=$B expect fail "is of the commit '$A'" save
name="save: the checked image"
expect ok "saved $id" save

forget
name="publish: a manual run"
GITHUB_EVENT_NAME=workflow_dispatch expect fail "only for a push" publish
name="publish: another branch"
GITHUB_REF=refs/heads/feature expect fail "only for a push" publish
name="publish: the default branch is not known"
DEFAULT_BRANCH='' GITHUB_REF=refs/heads/ expect fail "only for a push" publish
name="publish: the image of another commit"
GITHUB_SHA=$B expect fail "has no image of $B" publish
name="publish: not the checked image"
echo sha256:other >"$work/id" && cp "$DIRECTORY/id" "$work/right" && cp "$work/id" "$DIRECTORY/id"
expect fail "the checked one was sha256:other" publish
cp "$work/right" "$DIRECTORY/id"
same "$(tags)" ""

name="publish: a saved image that says another commit"
build "$B" other
docker tag "$LOCAL" "$IMAGE:sha-$A"
docker image inspect --format '{{.Id}}' "$LOCAL" >"$DIRECTORY/id"
cp "$DIRECTORY/image.tar.gz" "$work/right.tar.gz"
docker save "$IMAGE:sha-$A" | gzip -1 >"$DIRECTORY/image.tar.gz"
GITHUB_SHA=$A expect fail "is of the commit '$B'" publish
same "$(tags)" ""
export GITHUB_SHA=$A
name="publish: the saved image is gone"
rm "$DIRECTORY/image.tar.gz"
expect fail "run all jobs of this commit again" publish
cp "$work/right.tar.gz" "$DIRECTORY/image.tar.gz"
cp "$work/right" "$DIRECTORY/id"

forget
name="publish: a new image"
expect ok "image $id" publish
same "$(tags)" "sha-$A"
first=$(digest_of "sha-$A")
[[ $output == *"$first"* ]] || { echo "FAILED: $name: does not say $first: $output" >&2; exit 1; }

name="publish: a rerun without the saved image"
DIRECTORY=$work/nothing expect ok "already published: $first" publish

name="publish: another build of the same commit does not replace it"
build "$A" two
"$script" save >/dev/null
expect ok "already published: $first" publish
same "$(digest_of "sha-$A")" "$first"

name="version: outside the default branch"
GITHUB_REF=refs/heads/feature expect fail "only for a push" version 0.2.0
name="version: the commit has no image"
GITHUB_SHA=$B expect fail "there is no image" version 0.2.0
same "$(tags)" "sha-$A"
name="version: a new one"
expect ok "$first" version 0.2.0
same "$output" "$first"
same "$(digest_of 0.2.0)" "$first"
name="version: again"
expect ok "$first" version 0.2.0
name="version: it is another image"
build "$B" three
"$script" save >/dev/null
"$script" publish >/dev/null
expect fail "but the image of this commit is" version 0.2.0
same "$(digest_of 0.2.0)" "$first"

C=$(printf 'c%.0s' {1..40})
name="a named commit: not for a push"
COMMIT=$C expect fail "only for a push" publish
name="a named commit: not outside the default branch"
GITHUB_EVENT_NAME=schedule GITHUB_REF=refs/heads/feature COMMIT=$C expect fail "only for a push" publish
name="a named commit: not one"
GITHUB_EVENT_NAME=schedule COMMIT=main expect fail "only for a push" publish
name="a scheduled run without a commit"
GITHUB_EVENT_NAME=schedule expect fail "only for a push" publish
build "$C" four
export GITHUB_SHA=$B # that of the run
name="a named commit: the image of another one"
GITHUB_EVENT_NAME=schedule COMMIT=$A expect fail "is of the commit '$C'" save
name="a named commit in a scheduled run"
GITHUB_EVENT_NAME=schedule COMMIT=$C expect ok "saved" save
GITHUB_EVENT_NAME=schedule COMMIT=$C expect ok "$IMAGE:sha-$C is published" publish
name="a schedule, whose event does not name the default branch"
DEFAULT_BRANCH='' GITHUB_EVENT_NAME=schedule COMMIT=$C expect ok "already published" publish
name="a named commit in a manual run: its version"
GITHUB_EVENT_NAME=workflow_dispatch COMMIT=$C expect ok "$(digest_of "sha-$C")" version 0.3.0
same "$(digest_of 0.2.0)" "$first"

# A registry that refuses, and one that is not there.
python3 - "$work/port" <<'PY' &
import http.server, sys

class Refuse(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(403)
        self.end_headers()
        self.wfile.write(b"DENIED")

    def log_message(self, *args):
        pass

server = http.server.HTTPServer(("127.0.0.1", 0), Refuse)
with open(sys.argv[1], "w") as file:
    file.write(str(server.server_port))
server.serve_forever()
PY
server=$!
for _ in {1..50}; do [ -s "$work/port" ] || sleep 0.1; done
for mode in publish "version 0.2.0"; do
  # shellcheck disable=SC2086
  name="$mode: the registry refuses" IMAGE=localhost:$(cat "$work/port")/owner/component \
    expect fail "answers 403" $mode
  # shellcheck disable=SC2086
  name="$mode: there is no registry" IMAGE=localhost:1/owner/component \
    expect fail "does not answer" $mode
done

echo "$passed tests passed"
