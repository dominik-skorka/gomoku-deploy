#!/usr/bin/env bash
# A host for scripts/deploy.sh: plain containers on this machine, in the place
# of a real host.  Without Compose, mounted files and the Docker socket; a Caddy
# in front takes the place of the host's proxy and ends TLS, with a certificate
# authority of its own.  Used by scripts/test_deploy.sh and the workflow
# "Deploy", and an example for a real host: docs/DEPLOYMENT.md says what each
# command has to do.
#
#   deploy/hosts/runner.sh prepare|address|start SERVICE IMAGE [NAME=VALUE...]
#   deploy/hosts/runner.sh stop SERVICE
#   deploy/hosts/runner.sh remove
set -euo pipefail

name=gomoku-runner
certificate=${TMPDIR:-/tmp}/$name.crt

fail() {
  echo "FAILED: $1" >&2
  exit 1
}

# Creates what the services need around them, once.
prepare() {
  docker network inspect "$name" >/dev/null 2>&1 || docker network create "$name" >/dev/null
  docker inspect "$name-front" >/dev/null 2>&1 ||
    docker run --detach --name "$name-front" --network "$name" --publish 127.0.0.1:18080:80 --publish 127.0.0.1:18443:443 \
      "$(sed -nE 's/^FROM (caddy:.*)$/\1/p' "$(dirname "$0")/../edge/Dockerfile")" \
      sh -c 'printf "{\nlocal_certs\nskip_install_trust\n}\nhttp://localhost, https://localhost {\nreverse_proxy edge:8080\n}\n" |
        caddy run --adapter caddyfile --config -' >/dev/null
  for ((i = 0; i < 30; i++)); do
    ! docker exec "$name-front" cat /data/caddy/pki/authorities/local/root.crt >"$certificate" 2>/dev/null || return 0
    sleep 1
  done
  fail "the proxy has no certificate: $(docker logs "$name-front" 2>&1 | tail -n 5)"
}

address() {
  echo "URL=https://localhost:18443"
  echo "HTTP=http://localhost:18080"
  echo "CA=$certificate"
}

# Replaces the container of a service and waits until it is healthy.
start() {
  local service=$1 image=$2 options=() setting state
  shift 2
  for setting in "$@"; do options+=(--env "$setting"); done
  if [ "$service" = edge ]; then
    options+=(--read-only --cap-drop ALL --security-opt no-new-privileges
      --env TRUSTED_PROXIES="$(docker network inspect --format '{{(index .IPAM.Config 0).Subnet}}' "$name")")
  fi
  docker pull --quiet "$image" >/dev/null || fail "$service: the image $image cannot be downloaded"
  docker rm --force --volumes "$name-$service" >/dev/null 2>&1 || true
  docker run --detach --name "$name-$service" --network "$name" --network-alias "$service" "${options[@]}" "$image" >/dev/null
  for ((i = 0; i < 60; i++)); do
    sleep 1
    # The edge has no health check: it has to be running.
    state=$(docker inspect --format '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{else}}healthy{{end}}' "$name-$service")
    case $state in
      "running healthy") return ;;
      running*) ;;
      *) break ;;
    esac
  done
  fail "$service does not start ($state): $(docker logs "$name-$service" 2>&1 | tail -n 5)"
}

# Removes the container of a service, if there is one.
stop() {
  docker ps --all --quiet --filter "name=^$name-$1\$" | xargs --no-run-if-empty docker rm --force --volumes >/dev/null
}

remove() {
  docker ps --all --quiet --filter "name=^$name-" | xargs --no-run-if-empty docker rm --force --volumes >/dev/null
  docker network rm "$name" >/dev/null 2>&1 || true
  rm -f "$certificate"
}

case ${1:-} in
  prepare | address | remove) "$1" ;;
  start)
    [ $# -ge 3 ] || fail "usage: runner.sh start SERVICE IMAGE [NAME=VALUE...]"
    "$@"
    ;;
  stop)
    [ $# = 2 ] || fail "usage: runner.sh stop SERVICE"
    "$@"
    ;;
  *) fail "usage: runner.sh prepare|address|start|stop|remove" ;;
esac
