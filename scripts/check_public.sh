#!/usr/bin/env bash
# Checks what a site on the internet has to do beyond scripts/check_site.sh:
# HTTPS only, and only the API routes that the page uses
# (docs/adr/0003-hosted-form.md).
#
#   scripts/check_public.sh HTTPS-URL [HTTP-URL]
#
# HTTP-URL is the same site without HTTPS, if that is not http:// and the name
# in HTTPS-URL.  CURL_CA_BUNDLE names the certificate authority of a test.
set -euo pipefail

fail() {
  echo "FAILED: $1" >&2
  exit 1
}
[[ ${1:-} =~ ^https://([^/:]+)(:[0-9]+)?$ ]] || fail "usage: scripts/check_public.sh HTTPS-URL [HTTP-URL]"
site=$1 name=${BASH_REMATCH[1]}
plain=${2:-http://$name}

status() { curl --silent --show-error --max-time 30 --output /dev/null --path-as-is --write-out '%{http_code}' "$@"; }
header() { # NAME URL
  curl --silent --show-error --max-time 30 --head "$2" | tr -d '\r' | sed -nE "s/^$1: //Ip"
}
same() { [ "$2" = "$3" ] || fail "$1: '$2', expected '$3'"; }

same "$site/" "$(status "$site/")" 200
[[ $(header strict-transport-security "$site/") =~ ^max-age=[1-9][0-9]* ]] || fail "$site sends no Strict-Transport-Security"
# The proxy of the host may redirect with another status than the edge.
[[ $(status "$plain/a?b=c") =~ ^30[178]$ ]] || fail "$plain does not redirect to HTTPS: $(status "$plain/a?b=c")"
same "$plain, target of the redirect" "$(header location "$plain/a?b=c")" "https://$name/a?b=c"
same "$plain, HSTS over HTTP" "$(header strict-transport-security "$plain/")" ""
echo "ok    HTTP redirects to HTTPS, and HSTS is sent over HTTPS only"

move='{"board": {"size": 9}, "side_to_move": 1, "brain": "random"}'
json=(--header 'Content-Type: application/json')
api=/api-rust
same "POST $api/v1/move" "$(status "${json[@]}" --data "$move" "$site$api/v1/move")" 200
same "POST settings under $api" "$(status "${json[@]}" --data '{}' "$site$api/v1/brains/negamax/settings")" 200
for route in /v1/brains /v1/brains/negamax/settings; do
  same "GET $api$route" "$(status "$site$api$route")" 200
done
for route in /docs /redoc /openapi.json /versions /healthz /v1/games /v1%2Fgames /v1/brains/../games //v1/games /V1/games /v1/move /; do
  same "GET $api$route" "$(status "$site$api$route")" 404
  same "POST $api$route/" "$(status "${json[@]}" --data "$move" "$site$api$route/")" 404
done
for route in /api/v1/brains /api/v1/move /api/docs; do
  same "GET $route" "$(status "$site$route")" 404
  same "POST $route" "$(status "${json[@]}" --data "$move" "$site$route")" 404
done
echo "ok    only the routes of the page are open"
