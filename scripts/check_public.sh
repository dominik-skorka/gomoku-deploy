#!/usr/bin/env bash
# Checks what a site on the internet has to do beyond scripts/check_site.sh:
# HTTPS only, and only the public routes of the API
# (docs/adr/0003-hosted-form.md, docs/adr/0007-public-api.md).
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
same "POST /v1/move" "$(status "${json[@]}" --data "$move" "$site/v1/move")" 200
same "POST settings" "$(status "${json[@]}" --data '{}' "$site/v1/brains/negamax/settings")" 200
for route in /v1/brains /v1/brains/negamax/settings /v1/openapi.json /versions; do
  same "GET $route" "$(status "$site$route")" 200
done
for route in /v1 /v1/ /v1/evaluate /V1/evaluate /v1%2Fevaluate /v1/brains/../evaluate //v1/evaluate /x/../v1/evaluate \
  /v1/docs /v1/games /v1/move/x /v2/brains /V2/brains /v10/move /versions/x /api/v1/brains /api/v1/move /api/docs \
  /api-rust/v1/brains /api-rust/v1/move /API-RUST/v1/move /api-rust/versions; do
  same "GET $route" "$(status "$site$route")" 404
  same "POST $route" "$(status "${json[@]}" --data "$move" "$site$route")" 404
done
same "GET /v1/move" "$(status "$site/v1/move")" 404
for route in /v1/brains /v1/openapi.json /versions; do
  same "POST $route" "$(status "${json[@]}" --data "$move" "$site$route")" 404
done
echo "ok    only the public routes of the API are open"
