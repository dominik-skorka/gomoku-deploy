#!/usr/bin/env bash
# Plays the page against the real servers in a browser (tools/e2e): "About"
# against the manifest, a game on each shipped level on each server that the
# page offers, tic-tac-toe on its three levels, changed level settings, levels saved for a server that is no
# longer offered, and the wait when the limit of a server is used up.  Starts
# the site as Compose is set up (compose.build.yaml for a build) and leaves it
# running with its normal settings.  After a failure the log of the services is
# beside the screenshots.
#
#   scripts/check_play.sh
#
# Needs Node.js, and once: (cd tools/e2e && pnpm install && pnpm exec playwright install chromium)
set -euo pipefail
cd "$(dirname "$0")/.."

# A build from source may be of other commits or paths than the manifest's.
BUILT_REVISIONS=$(docker compose config --format json | jq --compact-output '
  {"gomoku-rs": .services["api-rust"], "gomoku-web": .services.web}
  | map_values(.build.args.REVISION // empty)')
export BUILT_REVISIONS

start() { docker compose up --detach --wait --wait-timeout 120; }
site=http://localhost:$(docker compose config --format json | jq --raw-output '.services.edge.ports[0].published')

finish() {
  local status=$?
  if [ "$status" != 0 ]; then
    mkdir -p tools/e2e/screenshots
    docker compose logs --no-color >tools/e2e/screenshots/site.log || true
    start || true
  fi
  exit "$status"
}
trap finish EXIT

# The games need more moves in a minute than the site allows.
GOMOKU_RATE_LIMIT_DEFAULT=100000/minute GOMOKU_RATE_LIMIT_COMPUTE=100000/minute start
node tools/e2e/play_web.mjs games "$site"

start
node tools/e2e/play_web.mjs rate-limit "$site"
