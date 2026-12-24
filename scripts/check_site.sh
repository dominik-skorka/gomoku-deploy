#!/usr/bin/env bash
# Starts the site from the images built last and checks it through the edge:
# every service is healthy, each component names its commit, the page gets the
# configuration of this repository, and each server answers a move.  The site
# keeps running; stop it with `docker compose down`.
#
#   scripts/check_site.sh
set -euo pipefail
cd "$(dirname "$0")/.."

fail() {
  echo "FAILED: $1" >&2
  docker compose ps --all >&2
  exit 1
}

docker compose up --detach --wait --wait-timeout 120 || fail "the site did not start"
echo "ok    every service is up"

# Asked from Compose, which also reads .env.
port=$(docker compose config --format json | jq --raw-output '.services.edge.ports[0].published')
site=http://localhost:$port
get() { curl --silent --show-error --fail --max-time 30 --retry 10 --retry-delay 1 --retry-all-errors "$site$1"; }
# The commit (or path) that compose.yaml, with the variables set, gives a service.
revision() { docker compose config --format json | jq --raw-output ".services[\"$1\"].build.args.REVISION"; }

for server in "api:/api:gomoku" "api-rust:/api-rust:gomoku-rs"; do
  IFS=: read -r service path engine <<<"$server"
  expected="$engine at $(revision "$service")"
  actual=$(get "$path/v1/brains/alphabeta/settings" | jq --raw-output '.engine | "\(.name) at \(.revision)"')
  [ "$actual" = "$expected" ] || fail "$path is '$actual', expected '$expected'"
  echo "ok    $path is $actual"

  body='{"board": {"size": 9}, "side_to_move": 1, "brain": "alphabeta"}'
  curl --silent --show-error --fail --max-time 30 --header 'Content-Type: application/json' \
    --data "$body" "$site$path/v1/move" | jq --exit-status '.move | has("row") and has("col")' >/dev/null ||
    fail "$path does not answer a move"
  echo "ok    $path answers a move"
done

# The page keeps the first 12 characters.
expected=$(revision web)
actual=$(get /version.json | jq --raw-output .revision)
[ "$actual" = "${expected:0:12}" ] || fail "the page is '$actual', expected '${expected:0:12}'"
echo "ok    the page is at $actual"
grep --quiet '<div id="root">' <<<"$(get /)" || fail "/ is not the page"
get /config/config.json | cmp --silent - config/config.json || fail "the page does not get config/config.json"
echo "ok    the page gets config/config.json"
