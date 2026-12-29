# shellcheck shell=bash
# What test_release.sh and test_nightly.sh have in common: small components
# with a registry in a container, a copy of this repository's files that has
# them, and `expect`.  To be sourced from the root of this repository, after
# `set -euo pipefail`; then the current directory is the copy.
# shellcheck disable=SC2034,SC2119,SC2120,SC2164  # used, called and run with `-e` by the scripts that source this file

work=$(mktemp -d)
registry=$(docker run --detach --publish 127.0.0.1::5000 registry:2)
finish() {
  docker rm --force --volumes "$registry" >/dev/null
  docker images --all --quiet --filter label=gomoku.test=release | sort -u |
    xargs --no-run-if-empty docker rmi --force >/dev/null
  rm -rf "$work"
}
trap finish EXIT
port=$(docker port "$registry" 5000/tcp | cut -d : -f 2)
curl --silent --fail --output /dev/null --retry 20 --retry-delay 1 --retry-all-errors "http://localhost:$port/v2/"

export GOMOKU_TEST_REGISTRY=localhost:$port/owner GOMOKU_TEST_SOURCES=file://$work/sources
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com
declare -A IMAGE=([gomoku]=gomoku-api [gomoku-rs]=gomoku-api-rust [gomoku-web]=gomoku-web)

source_of() { git -C "$work/sources/$1.git" "${@:2}"; }
# The component in the message keeps the hashes of the components apart.
commit() { source_of "$1" commit --quiet --allow-empty --message "$1: ${2:-more}" && source_of "$1" rev-parse HEAD; }
# publish COMPONENT COMMIT [REVISION]: an image of the commit that says REVISION.
publish() {
  local name=$GOMOKU_TEST_REGISTRY/${IMAGE[$1]}:sha-$2
  printf 'FROM scratch\nCOPY file /\n' | docker build --quiet --tag "$name" --label gomoku.test=release \
    --label "org.opencontainers.image.revision=${3:-$2}" --file - "$work/context" >/dev/null
  docker push --quiet "$name" >/dev/null
}

# Each component: a full release, a commit after it, a pre-release, one more.
mkdir "$work/context" && echo test >"$work/context/file"
declare -A FULL AFTER BETA LAST
for component in "${!IMAGE[@]}"; do
  git init --quiet --initial-branch=main "$work/sources/$component.git"
  source_of "$component" config uploadpack.allowFilter true
  commit "$component" >/dev/null
  FULL[$component]=$(commit "$component")
  source_of "$component" tag v0.9.0 HEAD^
  source_of "$component" tag v0.10.0
  AFTER[$component]=$(commit "$component")
  BETA[$component]=$(commit "$component")
  source_of "$component" tag v0.11.0-beta.1
  LAST[$component]=$(commit "$component")
  publish "$component" "${FULL[$component]}"
done
for revision in "${AFTER[gomoku-web]}" "${BETA[gomoku-web]}" "${LAST[gomoku-web]}"; do publish gomoku-web "$revision"; done

# This repository at the full releases, as 0.1.0-dev.
site=$work/site
mkdir "$site"
cp -R scripts config deploy compose.yaml compose.build.yaml compose.https.yaml "$site"
cd "$site"
sed -i "s|ghcr.io/dominik-skorka|$GOMOKU_TEST_REGISTRY|" compose.yaml config/release.json
sed -i "s|https://github.com/dominik-skorka|$GOMOKU_TEST_SOURCES|" compose.build.yaml
set_manifest() { jq "$1" config/release.json >"$work/manifest" && cp "$work/manifest" config/release.json; }
set_manifest '.version = "0.1.0-dev" | .date = null'
# set_changes [VERSION DATE]...: an entry for each version, in this order.
set_changes() {
  jq --null-input '{versions: [$ARGS.positional as $all | range(0; $all | length; 2) | {version: $all[.], date: $all[. + 1], changes: {en: ["News."], pl: ["Nowość."]}}]}' \
    --args "$@" >config/changelog.json
}
edit_changes() { jq "$1" config/changelog.json >"$work/changes" && cp "$work/changes" config/changelog.json; }
set_changes
git init --quiet --initial-branch=main
git init --quiet --bare "$work/origin.git"
git remote add origin "$work/origin.git"

passed=0
# expect ok|fail TEXT COMMAND...: the result, and a part of what it says.
expect() {
  local wanted=$1 text=$2 result=ok output
  shift 2
  output=$("$@" 2>&1) || result=fail
  if [ "$result" != "$wanted" ] || [[ $output != *"$text"* ]]; then
    echo "FAILED: $name: expected $wanted with '$text', got $result: $output" >&2
    exit 1
  fi
  passed=$((passed + 1))
  echo "ok    $name"
}
same() { [ "$1" = "$2" ] || { echo "FAILED: $name: '$1' is not '$2'" >&2; exit 1; }; }
