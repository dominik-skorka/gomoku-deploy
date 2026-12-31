#!/usr/bin/env bash
# Brings a published version of the website to a host and checks the public
# address.  Going back is the same with an older version.
#
#   scripts/deploy.sh HOST VERSION
#
#   scripts/deploy.sh runner 0.2.0    # containers on this machine
#
# HOST is a file in deploy/hosts/; docs/DEPLOYMENT.md says what it does and
# what to do when a deployment fails.  The images of the components are those
# of the manifest in the release, the edge is the image gomoku-edge of that
# version.  Nothing is changed before all of them are found.
#
# A version that has other services or addresses than this checkout knows is
# refused with status 3, before any change: scripts/go_back.sh deploys it.
#
# Needs curl, jq, openssl, and docker with Compose to read compose.yaml and to
# ask the registry.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/components.sh

[[ $# = 2 && $1 =~ ^[a-z0-9-]+$ && $2 =~ ^($RELEASED|$FOR_TESTS)$ ]] || fail "usage: scripts/deploy.sh HOST VERSION, such as runner 0.2.0"
version=$2 host=deploy/hosts/$1.sh
again="scripts/deploy.sh $1"
back="scripts/go_back.sh $1" # works for a version with other services too
[ -x "$host" ] || fail "there is no host $1 in deploy/hosts"
# The tests put their own here.
RELEASES=${GOMOKU_TEST_RELEASES:-https://github.com/dominik-skorka/gomoku-deploy/releases/download}
WAIT=${GOMOKU_DEPLOY_WAIT:-300} # seconds until the address has to show the version

# The version, as published.
mkdir "$work/release"
# published FILE MESSAGE: takes a file of the release, or says that it has none.
published() {
  local code=0 status
  status=$(curl --silent --show-error --fail --location --max-time 60 --retry 3 --write-out '%{http_code}' \
    --output "$work/release/$1" "$RELEASES/v$version/$1" 2>"$work/error") || code=$?
  [ "$code" != 0 ] || return 0
  # 37: a file:// address of the tests that does not exist.
  [[ $status = 404 || $code = 37 ]] || fail "the release v$version cannot be read: $(cat "$work/error")"
  fail "$2"
}
published release.json "v$version is not published"
published config.json "v$version cannot be deployed: its release has no config.json (from before the hosted form)"
[ "$(jq --raw-output .version "$work/release/release.json")" = "$version" ] || fail "the release v$version has the manifest of another version"

# What the scripts here start and check is that of this checkout.
made_of() { jq --compact-output '.components | keys' "$1/release.json" && jq --compact-output '[.apis[].base], has("levels")' "$1/config.json"; }
if [ "$(made_of "$work/release")" != "$(made_of config)" ]; then
  echo "FAILED: v$version has other services, addresses or files than this checkout.  Use its own scripts: scripts/go_back.sh $1 $version" >&2
  exit 3
fi
published levels-v1.json "v$version cannot be deployed: its release has no levels-v1.json"

declare -A image component=([api-rust]=gomoku-rs [web]=gomoku-web)
for service in api-rust web; do
  image[$service]=$(jq --raw-output ".components[\"${component[$service]}\"].image" "$work/release/release.json")
  [[ ${image[$service]} =~ @sha256:[0-9a-f]{64}$ ]] || fail "the manifest of v$version has no image of ${component[$service]} with a digest"
  docker buildx imagetools inspect --raw "${image[$service]}" >/dev/null 2>"$work/error" ||
    fail "$service: the registry does not give ${image[$service]}: $(cat "$work/error")"
done
edge=$REGISTRY/gomoku-edge
docker buildx imagetools inspect --raw "$edge:$version" >"$work/image" 2>"$work/error" ||
  fail "v$version has no image of the edge, or the registry does not give $edge:$version: $(cat "$work/error")"
image[edge]=$edge@sha256:$(sha256sum <"$work/image" | cut -d ' ' -f 1)
echo "ok    v$version is published, with three images"

# The settings of the services are those of compose.yaml, whatever is set on
# this machine; the host adds its own.
compose=$(env --ignore-environment PATH="$PATH" HOME="$HOME" SITE_FORM=public \
  docker compose --env-file /dev/null --file compose.yaml config --format json)
settings() {
  jq --raw-output --arg service "$1" \
    '.services[$service].environment // {} | to_entries[] | select(.value != null and .value != "") | "\(.key)=\(.value)"' <<<"$compose"
}

"$host" prepare
address=$("$host" address)
url=$(sed -n 's/^URL=//p' <<<"$address")
plain=$(sed -n 's/^HTTP=//p' <<<"$address")
authority=$(sed -n 's/^CA=//p' <<<"$address")
[[ $url == https://* ]] || fail "$host names no HTTPS address"
[ -z "$authority" ] || export CURL_CA_BUNDLE=$authority

# A page may need what older servers lack, never the other way round.  So to a
# newer version the server goes first, and to an older one the page.  The address
# names the version of the edge, which is the last one on the way up: if it
# shows the wanted version already, a deployment may have stopped halfway and
# left newer servers and a newer page, so this is a way back too.
before=$(curl --silent --fail --max-time 30 "$url/config/release.json" | jq --raw-output '.version // ""' 2>/dev/null) || before=
order=(api-rust web edge)
# Between a nightly and a snapshot version the time decides, not the name.
by_time() { echo "${1/-snapshot./-nightly.}"; }
if [ -n "$before" ] && [ "$({ by_time "$before" && by_time "$version"; } | highest)" = "$(by_time "$before")" ]; then
  order=(edge web api-rust)
fi
echo "      $url shows ${before:-no version}, now ${order[*]}"

changed=()
broken() {
  echo "Changed to v$version: ${changed[*]:-nothing}.  To repair it, run '$again $version' again." >&2
  [ -z "$before" ] || [ "$before" = "$version" ] || echo "To go back: $back $before" >&2
  fail "$1"
}
for service in "${order[@]}"; do
  mapfile -t values < <(settings "$service")
  "$host" start "$service" "${image[$service]}" "${values[@]}" || broken "$service was not changed, or does not work"
  changed+=("$service")
  echo "ok    $service is ${image[$service]}"
done

# The Python server, which versions up to 0.7.0 had.
"$host" stop api || broken "api was not removed"

# A host may show the old version for some time after it took the new one.
deadline=$((SECONDS + WAIT))
until curl --silent --max-time 30 "$url/config/release.json" | cmp --silent - "$work/release/release.json" &&
  RELEASE_FILES=$work/release scripts/check_site.sh "$url" >"$work/log" 2>&1; do
  if [ "$SECONDS" -ge "$deadline" ]; then
    [ ! -s "$work/log" ] || broken "after $WAIT s $url shows v$version, but does not work: $(tail -n 3 "$work/log")"
    broken "after $WAIT s $url does not show v$version, but '$(curl --silent --max-time 30 "$url/config/release.json" | jq --raw-output .version 2>/dev/null || true)'"
  fi
  sleep 5
  : >"$work/log"
done
cat "$work/log"
scripts/check_public.sh "$url" ${plain:+"$plain"} || broken "$url shows v$version, but is not safe for the internet"
echo "ok    $url runs v$version"
