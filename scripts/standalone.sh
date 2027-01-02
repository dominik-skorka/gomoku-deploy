#!/usr/bin/env bash
# Writes one Compose file that starts this version of the site without this
# repository.  It is compose.yaml with an image of the edge that contains the
# files that compose.yaml mounts (deploy/edge/Dockerfile).
#
#   scripts/standalone.sh IMAGE-OF-THE-EDGE >gomoku-VERSION.yaml
set -euo pipefail
cd "$(dirname "$0")/.."

edge=${1:?usage: standalone.sh IMAGE-OF-THE-EDGE}
version=$(scripts/version.sh)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# Variables such as HTTP_PORT stay variables.
docker compose --file compose.yaml config --no-interpolate --format json >"$work/clone.json"
# The image of the edge brings these two, and Docker the socket.  Any other file
# of this repository would be missing on other computers.
jq --exit-status '
  ([.services.edge.volumes[].target] | sort) == ["/etc/caddy/Caddyfile", "/srv/config"]
  and [.services | del(.edge)[] | (.volumes // [])[] | .source] - ["/var/run/docker.sock"] == []
  and all(.services[]; has("build") or has("env_file") | not)
  and ((.configs // {}) + (.secrets // {}) == {})' "$work/clone.json" >/dev/null || {
  echo "FAILED: compose.yaml needs files that a single file cannot bring" >&2
  exit 1
}
jq --arg edge "$edge" '.services.edge |= (.image = $edge | del(.volumes))' "$work/clone.json" >"$work/compose.json"
docker compose --file "$work/compose.json" config --no-interpolate --output "$work/compose.yaml"

cat <<END
# Gomoku $version: the whole site on one machine, in one file.
#
#   docker compose -f gomoku-$version.yaml up -d --remove-orphans   # http://localhost:8080
#   docker compose -f gomoku-$version.yaml down                     # stop + remove
#
# It takes the place of a site that runs from a clone of
# https://github.com/dominik-skorka/gomoku-deploy, whose README lists the
# variables, such as HTTP_PORT.  Made by scripts/standalone.sh there.
END
cat "$work/compose.yaml"
