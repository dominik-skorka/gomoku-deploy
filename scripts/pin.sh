#!/usr/bin/env bash
# Takes another commit of a component: writes its image, commit and version to
# config/release.json, compose.yaml and compose.build.yaml.
#
#   scripts/pin.sh COMPONENT COMMIT
#
#   scripts/pin.sh gomoku-web main      # the newest commit
#   scripts/pin.sh gomoku-rs v0.1.0     # a release
#
# COMPONENT is gomoku, gomoku-rs or gomoku-web.  The commit has to be on the
# default branch and to have an image, which its CI publishes after all checks
# have passed.  Needs git, jq and docker (to ask the registry).
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/components.sh

[ $# = 2 ] && [ -n "${IMAGE[$1]:-}" ] || fail "usage: scripts/pin.sh ${COMPONENTS[*]} COMMIT"
component=$1
image=$REGISTRY/${IMAGE[$component]}
prefix=${PREFIX[$component]}

fetch_history "$component"
commit=$(history "$component" rev-parse --verify --quiet "$2^{commit}") || fail "$component has no commit '$2'"
on_default_branch "$component" "$commit"
read -r version after <<<"$(version_of "$component" "$commit")"

docker buildx imagetools inspect --raw "$image:sha-$commit" >"$work/image" ||
  fail "$component: no image of $commit. The CI of that commit publishes it when all checks have passed"
digest=sha256:$(sha256sum <"$work/image" | cut -d ' ' -f 1)

jq --arg component "$component" --arg version "$version" --argjson after "$after" \
  --arg revision "$commit" --arg image "$image@$digest" \
  '.components[$component] = {version: $version, commits_after: $after, revision: $revision, image: $image}' \
  "$MANIFEST" >"$work/manifest"
sed -E "s|^( +image: )$image@sha256:[0-9a-f]{64}\$|\1$image@$digest|" compose.yaml >"$work/compose"
sed -E -e "s|(\\\$\{${prefix}_CONTEXT:-$SOURCES/$component\.git#)[0-9a-f]{40}|\1$commit|" \
  -e "s|(\\\$\{${prefix}_REVISION:-\\\$\{${prefix}_CONTEXT:-)[0-9a-f]{40}|\1$commit|" compose.build.yaml >"$work/build"
grep --quiet --fixed-strings "$image@$digest" "$work/compose" || fail "compose.yaml has no image $image to change"
[ "$(grep --count --fixed-strings "$commit" "$work/build")" = 2 ] || fail "compose.build.yaml does not have the two places of $component"
# Together, after everything that can fail.  `cat` keeps the files' modes.
cat "$work/manifest" >"$MANIFEST"
cat "$work/compose" >compose.yaml
cat "$work/build" >compose.build.yaml
echo "ok    $component: $version, $after commits after it, at $commit"
echo "      $image@$digest"
