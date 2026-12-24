#!/usr/bin/env bash
# Checks that both servers of the running site still serve the API that the
# page was built for.  Changes that break the page fail; additions do not,
# because the servers are updated before the page.
#
#   scripts/check_contract.sh
#
# The page's contract is openapi/v1.json at the commit in config/release.json,
# or in what the page was built from (compose.build.yaml, GOMOKU_WEB_CONTEXT).
set -euo pipefail
cd "$(dirname "$0")/.."

# https://github.com/oasdiff/oasdiff
oasdiff=tufin/oasdiff:v1.46.0@sha256:67581554d27e2ea46d16723da327be473d4d5480541f57dabb91fee8a7ae06cf
# What the page uses of the API.
routes=(/v1/move /v1/brains '/v1/brains/{name}/settings')

documents=$(mktemp --directory)
trap 'rm -rf "$documents"' EXIT
# The container's user reads them.
chmod 755 "$documents"

fail() {
  echo "FAILED: $1" >&2
  exit 1
}
get() { curl --silent --show-error --fail --location --max-time 30 --output "$documents/$1.json" "$2"; }

compose=$(docker compose config --format json)
context=$(jq --raw-output '.services.web.build.context // empty' <<<"$compose")
[ -n "$context" ] ||
  context=https://github.com/dominik-skorka/gomoku-web.git#$(jq --raw-output '.components["gomoku-web"].revision' config/release.json)
if [ -d "$context" ]; then
  cp "$context/openapi/v1.json" "$documents/page.json"
elif [[ $context =~ ^https://github\.com/(.+)\.git#(.+)$ ]]; then
  get page "https://raw.githubusercontent.com/${BASH_REMATCH[1]}/${BASH_REMATCH[2]}/openapi/v1.json" ||
    fail "the page's contract cannot be fetched"
else
  fail "no contract for a page from $context"
fi

site=http://localhost:$(jq --raw-output '.services.edge.ports[0].published' <<<"$compose")
get api "$site/api/v1/openapi.json" || fail "/api does not serve its contract"
get api-rust "$site/api-rust/v1/openapi.json" || fail "/api-rust does not serve its contract"

# Without this a route missing on both sides would be no difference.
for route in "${routes[@]}"; do
  for document in page api api-rust; do
    jq --exit-status --arg route "$route" '.paths | has($route)' "$documents/$document.json" >/dev/null ||
      fail "$document has no $route"
  done
done

# The routes as one pattern, with the braces taken literally.
pattern=$(printf '%s\n' "${routes[@]}" | sed 's/[{}]/\\&/g' | paste --serial --delimiters='|')
# oasdiff rates the loss of these fields lower, but the page may read the one
# and a server would ignore the other.
cat >"$documents/levels" <<'LEVELS'
response-optional-property-removed err
request-property-removed err
LEVELS
for server in api api-rust; do
  report=$(docker run --rm --volume "$documents:/documents:ro" "$oasdiff" breaking \
    /documents/page.json "/documents/$server.json" --match-path "^($pattern)\$" \
    --severity-levels /documents/levels --fail-on ERR 2>&1) ||
    fail "/$server does not serve what the page was built for: $report"
  echo "ok    /$server serves what the page was built for"
done
