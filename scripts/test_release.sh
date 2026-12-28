#!/usr/bin/env bash
# Tests pin.sh and check_release.sh on copies of this repository's files, with
# small components of their own and a registry in a container.
#
#   scripts/test_release.sh
set -euo pipefail
cd "$(dirname "$0")/.."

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
# As `expect` for check_release.sh, then back to the state before.
rejected() {
  expect fail "$1" scripts/check_release.sh
  git reset --quiet --hard
}
said() { jq --raw-output ".components[\"gomoku-web\"] | \"\(.version) \(.commits_after)\"" config/release.json; }
same() { [ "$1" = "$2" ] || { echo "FAILED: $name: '$1' is not '$2'" >&2; exit 1; }; }

name="pin: a release by its tag"
for component in "${!IMAGE[@]}"; do
  expect ok "$component: 0.10.0, 0 commits after it, at ${FULL[$component]}" scripts/pin.sh "$component" v0.10.0
done
git add --all && git commit --quiet --message start
name="check: what pin.sh wrote"
expect ok "the website is 0.1.0-dev" scripts/check_release.sh

name="pin: a commit after a release"
expect ok "0.10.0, 1 commits after it" scripts/pin.sh gomoku-web "${AFTER[gomoku-web]}"
same "$(git diff --numstat | cut -f 1,3 | tr '\t\n' '  ')" "2 compose.build.yaml 1 compose.yaml 3 config/release.json "
expect ok "the website is 0.1.0-dev" scripts/check_release.sh
name="pin: a pre-release"
expect ok "0.11.0-beta.1, 0 commits after it" scripts/pin.sh gomoku-web v0.11.0-beta.1
name="pin: the newest commit counts from the last full release"
expect ok "0.10.0, 3 commits after it" scripts/pin.sh gomoku-web HEAD
same "$(said)" "0.10.0 3"
git reset --quiet --hard

name="pin: no image"
expect fail "no image of ${AFTER[gomoku-rs]}" scripts/pin.sh gomoku-rs "${AFTER[gomoku-rs]}"
name="pin: no such commit"
expect fail "has no commit 'v9.9.9'" scripts/pin.sh gomoku-rs v9.9.9
name="pin: no such component"
expect fail "usage" scripts/pin.sh gomoku-cli main
source_of gomoku-web checkout --quiet -b feature
branch=$(commit gomoku-web "on a branch")
source_of gomoku-web checkout --quiet main
publish gomoku-web "$branch"
name="pin: a commit of another branch"
expect fail "is not on the default branch" scripts/pin.sh gomoku-web "$branch"
same "$(git status --porcelain)" ""

name="check: a commit of another branch"
sed -i "s/${FULL[gomoku-web]}/$branch/" compose.build.yaml config/release.json
rejected "is not on the default branch"
other=$(printf '0%.0s' {1..64})
name="check: another image in compose.yaml"
sed -i -E "s/(gomoku-web@sha256:).*/\1$other/" compose.yaml
rejected "compose.yaml starts"
name="check: a tag instead of a digest"
sed -i -E "s/(gomoku-web)@sha256:.*/\1:0.10.0/" compose.yaml
rejected "without a digest"
name="check: another project's image without a digest"
sed -i -E "s/(image: caddy:[^@]*)@.*/\1/" compose.yaml
rejected "without a digest"
name="check: another Caddy in the image of the edge"
sed -i -E "s/^(FROM caddy:.*@sha256:).*/\1$other/" deploy/edge/Dockerfile
rejected "the same Caddy"
name="check: another commit in the build"
sed -i "s/#${FULL[gomoku-web]}/#${LAST[gomoku-web]}/" compose.build.yaml
rejected "compose.build.yaml builds"
name="check: another commit told to the build"
sed -i "s/:-${FULL[gomoku-web]}/:-${LAST[gomoku-web]}/" compose.build.yaml
rejected "compose.build.yaml names the commit"
name="check: a wrong version"
set_manifest '.components["gomoku-web"].version = "0.9.0"'
rejected "is '0.10.0 0'"
name="check: a wrong number of commits"
set_manifest '.components["gomoku-web"].commits_after = 1'
rejected "is '0.10.0 0'"
name="check: a number of commits that is text"
set_manifest '.components["gomoku-web"].commits_after = "0"'
rejected "commits_after is not a number"
name="check: an image that does not exist"
sed -i -E "s/(gomoku-web@sha256:)[0-9a-f]*/\1$other/" compose.yaml config/release.json
rejected "does not give the image"
name="check: the image of another commit"
publish gomoku-web "${AFTER[gomoku-web]}" "${LAST[gomoku-web]}"
scripts/pin.sh gomoku-web "${AFTER[gomoku-web]}" >/dev/null
rejected "the image is of the commit '${LAST[gomoku-web]}'"
name="check: a component is missing"
set_manifest 'del(.components["gomoku-web"])'
rejected "exactly the components"

name="check: a full version with a development component"
scripts/pin.sh gomoku-web "${LAST[gomoku-web]}" >/dev/null
set_manifest '.version = "0.1.0" | .date = "2027-01-02"'
rejected "needs a full release of gomoku-web"
name="check: a full version with a pre-release of a component"
scripts/pin.sh gomoku-web v0.11.0-beta.1 >/dev/null
set_manifest '.version = "0.1.0" | .date = "2027-01-02"'
rejected "needs a full release of gomoku-web"
name="check: a pre-release with a development component"
scripts/pin.sh gomoku-web "${LAST[gomoku-web]}" >/dev/null
set_manifest '.version = "0.1.0-beta.1" | .date = "2027-01-02"'
set_changes 0.1.0-beta.1 2027-01-02
expect ok "the website is 0.1.0-beta.1" scripts/check_release.sh
git reset --quiet --hard
name="check: a release without its date"
set_manifest '.version = "0.1.0"'
rejected "needs its date"
name="check: a date without a release"
set_manifest '.date = "2027-01-02"'
rejected "has no date"
name="check: not a version"
set_manifest '.version = "1.0"'
rejected "is not X.Y.Z"

name="check: a release without its changes"
set_manifest '.version = "0.1.0" | .date = "2027-01-02"'
rejected "needs the changes of 0.1.0"
name="check: a release whose changes have another date"
set_manifest '.version = "0.1.0" | .date = "2027-01-02"'
set_changes 0.1.0 2027-01-01
rejected "needs the changes of 0.1.0"
name="check: changes of a version that is not released"
set_changes 0.1.0 2027-01-02
rejected "is not released yet"
name="check: changes in one language"
set_changes 0.0.1 2027-01-01
edit_changes 'del(.versions[0].changes.pl)'
rejected "in English and Polish"
name="check: a change without a text"
set_changes 0.0.1 2027-01-01
edit_changes '.versions[0].changes.pl = [" "]'
rejected "in English and Polish"
name="check: a change that is missing in one language"
set_changes 0.0.1 2027-01-01
edit_changes '.versions[0].changes.en += ["More."]'
rejected "not the same number of changes"
name="check: changes without a date"
set_changes 0.0.1 soon
rejected "needs its date"
name="check: changes of no version"
set_changes 0.0.1-dev 2027-01-01
rejected "has no version"
name="check: the oldest changes first"
set_changes 0.0.9 2027-01-01 0.0.10 2027-01-01
rejected "newest first"
name="check: changes of a version twice"
set_changes 0.0.1 2027-01-01 0.0.1 2027-01-01
rejected "each version once"
name="check: changes of a pre-release after its version"
set_changes 0.0.1 2027-01-02 0.0.1-rc.1 2027-01-01
rejected "a pre-release is only the first entry"
name="check: changes that are not JSON"
echo '[' >config/changelog.json
rejected "cannot be read"
name="check: an empty file of changes"
: >config/changelog.json
rejected "cannot be read"
name="check: no list of changes"
echo '[]' >config/changelog.json
rejected "there is no list of versions"

name="check: a full version of released components"
set_manifest '.version = "0.1.0" | .date = "2027-01-02"'
set_changes 0.1.0 2027-01-02 0.0.10 2027-01-01 0.0.9 2027-01-01
expect ok "the website is 0.1.0" scripts/check_release.sh
git commit --quiet --all --message release && git tag v0.1.0 && git push --quiet origin v0.1.0
git tag --delete v0.1.0 >/dev/null
name="check: the published version itself"
expect ok "the website is 0.1.0" scripts/check_release.sh
name="check: another level under a published version"
echo '{}' >config/config.json
rejected "v0.1.0 is published, and this is something else"
name="check: the same change in the next version"
echo '{}' >config/config.json
set_manifest '.version = "0.1.1-dev" | .date = null'
expect ok "the website is 0.1.1-dev" scripts/check_release.sh
git reset --quiet --hard
name="check: the published version as a development one"
set_manifest '.version = "0.1.0-dev" | .date = null'
rejected "has to be the next version"
name="check: a pre-release of the published version"
set_manifest '.version = "0.1.0-beta.2"'
rejected "has to be the next version"
name="check: a component's commit gets a tag after it was published here"
scripts/pin.sh gomoku-web "${LAST[gomoku-web]}" >/dev/null
set_manifest '.version = "0.2.0-beta.1" | .date = "2027-01-03"'
set_changes 0.2.0-beta.1 2027-01-03 0.1.0 2027-01-02
git commit --quiet --all --message beta && git push --quiet origin HEAD:refs/tags/v0.2.0-beta.1
source_of gomoku-web tag v0.11.0
expect ok "the website is 0.2.0-beta.1" scripts/check_release.sh
set_manifest '.version = "0.2.0-beta.2"'
rejected "is '0.11.0 0'"
name="check: the tags cannot be read"
git remote set-url origin "$work/nothing.git"
rejected "cannot be read"

echo "ok    $passed checks"
