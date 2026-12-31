#!/usr/bin/env bash
# Tests pin.sh and check_release.sh on copies of this repository's files, with
# small components of their own and a registry in a container.
#
#   scripts/test_release.sh
set -euo pipefail
cd "$(dirname "$0")/.."

. scripts/testing.sh

# As `expect` for check_release.sh, then back to the state before.
rejected() {
  expect fail "$1" scripts/check_release.sh
  git reset --quiet --hard
}
said() { jq --raw-output ".components[\"gomoku-web\"] | \"\(.version) \(.commits_after)\"" config/release.json; }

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

name="check: levels in config.json"
jq '.levels = []' config/config.json >"$work/edited" && cp "$work/edited" config/config.json
rejected "config/config.json has levels"
name="check: a level that is there twice"
jq '.levels += .levels[:1]' config/levels-v1.json >"$work/edited" && cp "$work/edited" config/levels-v1.json
rejected "an id is used twice"
name="check: an unknown default level"
jq '.defaultLevel = "gone"' config/levels-v1.json >"$work/edited" && cp "$work/edited" config/levels-v1.json
rejected "the default level gone is not one of the levels"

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
