#!/usr/bin/env bash
# Starts the site and checks it through the edge: every service is healthy and
# runs the image of config/release.json, each component names its commit, the
# page gets the configuration of this repository, and the server answers
# a move.  The site keeps running; stop it with `docker compose down`.
#
#   scripts/check_site.sh [URL]
#
# With a URL it starts nothing and checks what that address shows, against
# config/release.json; CURL_CA_BUNDLE names the certificate authority of a test.
# RELEASE_FILES names a directory with the release.json, config.json and levels-v1.json of
# another version to compare with.
#
# After a build from source (COMPOSE_FILE, see compose.build.yaml) it expects
# that build and the commits or paths that it was built from.
set -euo pipefail
cd "$(dirname "$0")/.."

site=${1:-}
started=$([ -n "$site" ] || echo yes)
fail() {
  echo "FAILED: $1" >&2
  [ -z "$started" ] || docker compose ps --all >&2
  exit 1
}

files=${RELEASE_FILES:-config}
compose='{}'
[ -n "${RELEASE_FILES:-}" ] || compose=$(docker compose config --format json)
# What a component says in config/release.json, or what its build says.
pinned() { jq --raw-output ".components[\"$1\"].$2" "$files/release.json"; }
built() { jq --raw-output ".services[\"$1\"] | select(.build) | $2" <<<"$compose"; }
revision() { # SERVICE COMPONENT
  local built
  built=$(built "$1" .build.args.REVISION)
  echo "${built:-$(pinned "$2" revision)}"
}

if [ -n "$started" ]; then
  docker compose up --detach --wait --wait-timeout 120 || fail "the site did not start"
  echo "ok    every service is up"

  for service in api-rust:gomoku-rs web:gomoku-web; do
    IFS=: read -r service component <<<"$service"
    expected=$(built "$service" .image)
    expected=${expected:-$(pinned "$component" image)}
    containers=$(docker compose ps --quiet "$service")
    [ -n "$containers" ] || fail "$service has no container"
    while read -r container; do
      actual=$(docker inspect --format '{{.Config.Image}}' "$container")
      [ "$actual" = "$expected" ] || fail "$service runs '$actual', expected '$expected'"
    done <<<"$containers"
    echo "ok    $service runs $expected"
  done

  site=http://localhost:$(jq --raw-output '.services.edge.ports[0].published' <<<"$compose")
fi
get() { curl --silent --show-error --fail --max-time 30 --retry 10 --retry-delay 1 --retry-all-errors "$site$1"; }

expected="gomoku-rs at $(revision api-rust gomoku-rs)"
actual=$(get /v1/brains/alphabeta/settings | jq --raw-output '.engine | "\(.name) at \(.revision)"')
[ "$actual" = "$expected" ] || fail "/v1 is '$actual', expected '$expected'"
echo "ok    /v1 is $actual"

body='{"board": {"size": 9}, "side_to_move": 1, "brain": "alphabeta"}'
curl --silent --show-error --fail --max-time 30 --header 'Content-Type: application/json' \
  --data "$body" "$site/v1/move" | jq --exit-status '.move | has("row") and has("col")' >/dev/null ||
  fail "/v1 does not answer a move"
echo "ok    /v1 answers a move"

# Versions up to 0.7.0 have no tic-tac-toe.  If the page or the server has it, both must.
offers=$(get /locales/en.json | jq '.levels | has("tictactoe-hard")')
lists=$(get /v1/brains | jq 'any(.brains[]; .name == "tictactoe")')
[ "$offers" = "$lists" ] || fail "tic-tac-toe against the computer: on the page '$offers', on the server '$lists'"
if [ "$lists" = true ]; then
  # X has two in the first row, so the only move that does not lose is the third point there.
  body='{"board": {"size": 3, "grid": [[1, 1, 0], [0, 2, 0], [0, 0, 0]]}, "side_to_move": 2, "win_length": 3, "brain": "tictactoe"}'
  curl --silent --show-error --fail --max-time 30 --header 'Content-Type: application/json' \
    --data "$body" "$site/v1/move" | jq --exit-status '.move | .row == 0 and .col == 2' >/dev/null ||
    fail "/v1 does not play tic-tac-toe"
  echo "ok    /v1 plays tic-tac-toe"
else
  echo "ok    neither the page nor the server has tic-tac-toe against the computer: not checked"
fi

# The path that the server names is the one that a client can use.
get /versions | jq --exit-status 'any(.versions[]; .path == "/v1")' >/dev/null || fail "/versions does not name /v1"
get /v1/openapi.json | jq --exit-status '.paths | has("/v1/move")' >/dev/null || fail "/v1/openapi.json does not name /v1/move"
echo "ok    /versions and the OpenAPI document name the paths of the site"

# The public form closes it.
if [ -n "$started" ] && [ "$(jq --raw-output '.services.edge.environment.SITE_FORM // "local"' <<<"$compose")" = local ]; then
  actual=$(curl --silent --show-error --max-time 30 "$site/v2/brains" | jq --raw-output .code)
  [ "$actual" = unsupported_version ] || fail "/v2/brains answers with the code '$actual', expected 'unsupported_version'"
  echo "ok    /v2 is an unsupported version"
fi

# Without its rule in the Caddyfile the page would answer, with status 200.
for route in /api/v1/brains /api-rust/v1/brains /api-rust/v1/move; do
  actual=$(curl --silent --show-error --max-time 30 --output /dev/null --write-out '%{http_code}' "$site$route")
  [ "$actual" = 404 ] || fail "$route answers with status $actual, expected 404"
done
echo "ok    nothing answers under /api and /api-rust"

# The page keeps the first 12 characters.
expected=$(revision web gomoku-web)
actual=$(get /version.json | jq --raw-output .revision)
[ "$actual" = "${expected:0:12}" ] || fail "the page is '$actual', expected '${expected:0:12}'"
echo "ok    the page is at $actual"
html=$(get /)
grep --quiet '<div id="root">' <<<"$html" || fail "/ is not the page"

# A browser runs an inline script only if the policy has its hash.
policy=$(curl --silent --show-error --fail --max-time 30 --head "$site/" | grep --ignore-case '^content-security-policy:') ||
  fail "the page has no Content-Security-Policy"
rest=$html
while [[ $rest == *"<script>"* ]]; do
  rest=${rest#*<script>}
  hash=$(printf %s "${rest%%</script>*}" | openssl dgst -sha256 -binary | base64)
  [[ $policy == *"'sha256-$hash'"* ]] ||
    fail "the policy in deploy/edge/Caddyfile does not allow an inline script of the page: it needs 'sha256-$hash'"
done
echo "ok    the policy allows the inline scripts of the page"

# Versions up to 0.4.0 have none, and a release does not bring it along.
if [ -e "$files/changelog.json" ]; then
  get /config/changelog.json | cmp --silent - "$files/changelog.json" || fail "the page does not get $files/changelog.json"
  echo "ok    the page gets $files/changelog.json"
fi
get /config/release.json | cmp --silent - "$files/release.json" || fail "the page does not get $files/release.json"
echo "ok    the page gets $files/release.json"
# DEFRAG_ENABLED and DEFRAG_IDLE_SECONDS of the edge may change this one field.
without() { jq --sort-keys 'del(.idleDefragSeconds)' "$@"; }
actual=$(get /config/config.json | without) || fail "the page gets no config.json"
[ "$actual" = "$(without "$files/config.json")" ] || fail "the page does not get $files/config.json"
echo "ok    the page gets $files/config.json"
get /config/levels-v1.json | cmp --silent - "$files/levels-v1.json" || fail "the site does not serve $files/levels-v1.json"
echo "ok    the site serves $files/levels-v1.json"

while IFS=$'\t' read -r id brain body; do
  answer=$(curl --silent --show-error --max-time 30 --header 'Content-Type: application/json' \
    --data "$body" --write-out '\n%{http_code}' "$site/v1/brains/$brain/settings") || fail "the server does not answer about the level $id"
  [ "${answer##*$'\n'}" = 200 ] || fail "the server does not take the level $id: ${answer%$'\n'*}"
done < <(jq --raw-output '.levels[] | [.id, .brain, ({brain_overrides: .overrides} | tojson)] | join("\t")' "$files/levels-v1.json")
echo "ok    the server takes every level"
