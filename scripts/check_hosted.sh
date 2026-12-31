#!/usr/bin/env bash
# Checks the hosted form of the site (docs/adr/0003-hosted-form.md): the images
# as plain containers, without Compose, files of this repository or the Docker
# socket, as a host would run them.  A second Caddy takes the place of the
# host's proxy: it ends TLS, with a certificate of its own.
#
#   scripts/check_hosted.sh
#
# Checks HTTPS, the open and closed routes, the client's address, the rights of
# the containers and a certificate at the edge, then what check_site.sh checks,
# and plays in the browser.  Removes its containers at the end.  Needs what
# check_play.sh needs, and builds the image of the edge as gomoku-edge:local;
# REVISION is the commit that it names.
set -euo pipefail
cd "$(dirname "$0")/.."

work=$(mktemp -d)
name=gomoku-hosted-$$
containers=()
finish() {
  local status=$?
  if [ "$status" != 0 ]; then
    mkdir -p tools/e2e/screenshots
    for container in "${containers[@]}"; do
      echo "== $container" && docker logs "$container"
    done >tools/e2e/screenshots/hosted.log 2>&1 || true
  fi
  [ ${#containers[@]} = 0 ] || docker rm --force --volumes "${containers[@]}" >/dev/null || true
  docker network rm "$name" >/dev/null || true
  rm -rf "$work"
  exit "$status"
}
fail() {
  echo "FAILED: $1" >&2
  exit 1
}

compose=$(docker compose config --format json)
image() { jq --raw-output ".services[\"$1\"].image" <<<"$compose"; }
docker network create "$name" >/dev/null
trap finish EXIT
docker build --quiet --file deploy/edge/Dockerfile --tag gomoku-edge:local --build-arg REVISION="${REVISION:-unknown}" . >/dev/null
network=$(docker network inspect --format '{{(index .IPAM.Config 0).Subnet}}' "$name")

# start NAME OPTIONS... IMAGE [COMMAND...]: a container that others reach as NAME.
start() {
  docker run --detach --name "$name-$1" --network "$name" --network-alias "$1" "${@:2}" >/dev/null
  containers+=("$name-$1")
}
# As strict as a host may be.
edge() {
  start "$1" --read-only --cap-drop ALL --security-opt no-new-privileges "${@:2}"
}
port() { docker port "$name-$1" "$2/tcp" | head -n 1 | cut -d : -f 2; }

# The names differ from those of Compose: the edge learns them from variables.
servers() { # SUFFIX LIMIT
  start "python-$1" --env GOMOKU_API__RATE_LIMIT_DEFAULT=100000/minute --env GOMOKU_API__RATE_LIMIT_COMPUTE="$2" \
    "$(image api)"
  start "rust-$1" --env GOMOKU_API__RATE_LIMIT_DEFAULT=100000/minute --env GOMOKU_API__RATE_LIMIT_COMPUTE="$2" \
    --env GOMOKU_API__TRUSTED_PROXIES="[\"$network\"]" "$(image api-rust)"
}
servers open 100000/minute
servers limited 3/day
start page "$(image web)"

open=(--env API_HOST=python-open --env API_RUST_HOST=rust-open --env WEB_HOST=page)
few=(--env API_HOST=python-limited --env API_RUST_HOST=rust-limited --env WEB_HOST=page)
edge edge "${open[@]}" --env SITE_FORM=public --env TRUSTED_PROXIES="$network" --publish 127.0.0.1::8080 gomoku-edge:local
edge edge-limited "${few[@]}" --env TRUSTED_PROXIES="$network" --publish 127.0.0.1::8080 gomoku-edge:local
edge edge-alone "${few[@]}" --publish 127.0.0.1::8080 gomoku-edge:local
# A tmpfs, because Caddy keeps the certificate in /data.
edge edge-tls "${open[@]}" --env SITE_FORM=public --env SITE_ADDRESS=localhost --tmpfs /data:uid=1000,gid=1000 \
  --publish 127.0.0.1::8080 --publish 127.0.0.1::8443 gomoku-edge:local
# With a policy for another page.
edge edge-other "${open[@]}" --publish 127.0.0.1::8080 gomoku-edge:local \
  sh -c "sed \"s/'sha256-[^']*'/'sha256-other'/\" /etc/caddy/Caddyfile | caddy run --adapter caddyfile --config -"
printf '{\n\tlocal_certs\n\tskip_install_trust\n}\nhttp://localhost, https://localhost {\n\treverse_proxy edge:8080\n}\n' >"$work/Caddyfile"
start front --publish 127.0.0.1::80 --publish 127.0.0.1::443 \
  --volume "$work/Caddyfile:/etc/caddy/Caddyfile:ro" "$(image edge)"

for server in python-open rust-open python-limited rust-limited page; do
  for ((i = 0; ; i++)); do
    [ "$(docker inspect --format '{{.State.Health.Status}}' "$name-$server")" != healthy ] || break
    [ "$i" -lt 60 ] || fail "$server is not healthy"
    sleep 1
  done
done
echo "ok    the images start"

for container in "${containers[@]}"; do
  [ "$container" != "$name-front" ] || continue
  [ "$(docker inspect --format '{{len .Mounts}}' "$container")" = 0 ] || fail "$container has a mount"
  user=$(docker exec "$container" id -u)
  [ "$user" != 0 ] || fail "$container runs as root"
done
echo "ok    no container has a mounted file or the Docker socket, and none runs as root"
if docker run --rm --env SITE_FORM=other gomoku-edge:local >"$work/log" 2>&1; then fail "the edge starts with SITE_FORM=other"; fi
grep --quiet 'File to import not found: other' "$work/log" || fail "the edge does not name the wrong SITE_FORM"
echo "ok    the edge does not start with an unknown SITE_FORM"

front=https://localhost:$(port front 443)
direct=http://localhost:$(port edge 8080)
own=https://localhost:$(port edge-tls 8443)
# The certificates of the proxy and of the edge.
for container in front edge-tls; do
  for ((i = 0; i < 30; i++)); do
    docker exec "$name-$container" cat /data/caddy/pki/authorities/local/root.crt >"$work/$container.crt" 2>/dev/null && break
    sleep 1
  done
done
ask() { curl --silent --show-error --max-time 30 --output /dev/null --path-as-is "$@"; }
status() { ask --write-out '%{http_code}' "$@"; }
header() { # NAME CURL-OPTIONS...
  curl --silent --show-error --max-time 30 --head "${@:2}" | tr -d '\r' | sed -nE "s/^$1: //Ip"
}
same() { [ "$2" = "$3" ] || fail "$1: '$2', expected '$3'"; }

CURL_CA_BUNDLE=$work/front.crt scripts/check_public.sh "$front" "http://localhost:$(port front 80)"
echo "      ... and with a certificate at the edge:"
CURL_CA_BUNDLE=$work/edge-tls.crt scripts/check_public.sh "$own" "http://localhost:$(port edge-tls 8080)"
# What the edge itself does, exactly; a host's proxy may do it in another way.
for http in "$(port front 80)" "$(port edge-tls 8080)"; do
  same "redirect" "$(status "http://localhost:$http/")" 308
done
same "HSTS" "$(header strict-transport-security --cacert "$work/front.crt" "$front/")" max-age=86400
same "HSTS with a certificate at the edge" "$(header strict-transport-security --cacert "$work/edge-tls.crt" "$own/")" max-age=86400
same "health of the edge over HTTP" "$(status "$direct/healthz")" 200
same "health of the edge over HTTP, HSTS" "$(header strict-transport-security "$direct/healthz")" ""
echo "ok    HSTS is for one day, and the edge answers a health check over HTTP"

move='{"board": {"size": 9}, "side_to_move": 1, "brain": "random"}'
json=(--header 'Content-Type: application/json')
# asks URL ADDRESSES...: the status of a move for each X-Forwarded-For.
asks() {
  local url=$1 address
  shift
  for address in "$@"; do
    printf '%s ' "$(status "${json[@]}" --header "X-Forwarded-For: $address" --data "$move" "$url/v1/move")"
  done
}
limited=http://localhost:$(port edge-limited 8080)
alone=http://localhost:$(port edge-alone 8080)
for api in /api /api-rust; do
  a=203.0.113.1 b=203.0.113.2
  same "$api, one client behind a proxy" "$(asks "$limited$api" $a $a $a $a)" "200 200 200 429 "
  same "$api, the same client with invented addresses" "$(asks "$limited$api" "198.51.100.1, $a" "198.51.100.2, $a")" "429 429 "
  same "$api, another client" "$(asks "$limited$api" $b)" "200 "
  # Nobody told this edge about a proxy: all are the same client.
  same "$api without a known proxy" "$(asks "$alone$api" 192.0.2.1 192.0.2.2 192.0.2.3 192.0.2.4)" "200 200 200 429 "
done
echo "ok    each client has a limit of its own, and an invented address does not avoid it"

# The variables for the idle defragmentation, for hosts that cannot change config.json.
https=(--header 'X-Forwarded-Proto: https')
settings=http://localhost:$(port edge 8080)/config/config.json
curl --silent --show-error --fail --max-time 30 "${https[@]}" "$settings" | cmp --silent - config/config.json ||
  fail "config.json is changed without a variable"
shipped=$(jq .idleDefragSeconds config/config.json)
same "idleDefragSeconds of config.json, off by default" "$shipped" 0
number=0
# defrag SECONDS VARIABLE=VALUE...: what the page gets with these variables.
defrag() {
  local expected=$1 options=() variable
  shift
  for variable in "$@"; do options+=(--env "$variable"); done
  number=$((number + 1))
  edge "edge-defrag-$number" "${open[@]}" --env SITE_FORM=public "${options[@]}" --publish 127.0.0.1::8080 gomoku-edge:local
  settings=http://localhost:$(port "edge-defrag-$number" 8080)/config/config.json
  same "type of config.json with $*" "$(curl --silent --max-time 30 --retry 10 --retry-delay 1 --retry-all-errors "${https[@]}" \
    --output "$work/config.json" --write-out '%{http_code} %{content_type}' "$settings")" "200 application/json"
  same "config.json with $*" "$(jq --sort-keys . "$work/config.json")" \
    "$(jq --sort-keys ".idleDefragSeconds = $expected" config/config.json)"
}
defrag 0 DEFRAG_ENABLED=false
defrag 0 DEFRAG_ENABLED=false DEFRAG_IDLE_SECONDS=120
defrag 30 DEFRAG_ENABLED=true
defrag 120 DEFRAG_ENABLED=true DEFRAG_IDLE_SECONDS=120
defrag 120 DEFRAG_IDLE_SECONDS=120
defrag 0 DEFRAG_IDLE_SECONDS=0
defrag 86400 DEFRAG_IDLE_SECONDS=86400
for wrong in abc -1 86401 1.5; do defrag "$shipped" DEFRAG_IDLE_SECONDS="$wrong"; done
echo "ok    the idle defragmentation is off, variables turn it on or set its time, and a wrong value changes nothing"

if scripts/check_site.sh "http://localhost:$(port edge-other 8080)" >"$work/log" 2>&1; then
  fail "check_site.sh takes a policy with another hash"
fi
grep --quiet 'does not allow an inline script' "$work/log" || fail "check_site.sh does not notice another hash: $(cat "$work/log")"
echo "ok    a policy that does not fit the page is noticed"

CURL_CA_BUNDLE=$work/front.crt scripts/check_site.sh "$front"
BUILT_REVISIONS=$(jq --compact-output '
  {gomoku: .services.api, "gomoku-rs": .services["api-rust"], "gomoku-web": .services.web}
  | map_values(.build.args.REVISION // empty)' <<<"$compose") NODE_EXTRA_CA_CERTS=$work/front.crt \
  node tools/e2e/play_web.mjs games "$front"
