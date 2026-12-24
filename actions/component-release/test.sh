#!/usr/bin/env bash
# Tests component-release.sh on small temporary repositories, with a fake gh
# that keeps tags and releases in files.  Nothing is published.
#
#   actions/component-release/test.sh
set -euo pipefail

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# A copy, beside a fake of the action that it calls for the image.
mkdir -p "$work/actions/component-image"
cp -R "$(dirname "$0")" "$work/actions/component-release"
script=$work/actions/component-release/component-release.sh
cat >"$work/actions/component-image/component-image.sh" <<'IMAGE'
#!/usr/bin/env bash
[ ! -e "$STATE/no-image" ] || { echo "FAILED: there is no image" >&2; exit 1; }
[ ! -s "$STATE/releases" ] || { echo "fake image: the release came first" >&2; exit 1; }
echo "$IMAGE $*" >>"$STATE/images"
echo sha256:123
IMAGE
chmod +x "$work/actions/component-image/component-image.sh"
export GITHUB_REPOSITORY=owner/component PULL_REQUEST=7
export GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/main DEFAULT_BRANCH=main
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com

mkdir "$work/bin"
cat >"$work/bin/gh" <<'GH'
#!/usr/bin/env bash
# State: $STATE/title, tags ("name commit"), releases ("name flags"), notes,
# draft (one release as JSON), files/ (attached);
# broken: requests with this text fail without output; wrong-tag: a new tag
# names this commit.
set -euo pipefail
if [ -s "$STATE/broken" ] && [[ $* == *"$(cat "$STATE/broken")"* ]]; then exit 1; fi
case "$*" in
  "api repos/owner/component/pulls/7") jq --null-input --rawfile title "$STATE/title" '{title: ($title | rtrimstr("\n"))}' ;;
  "api repos/owner/component/git/matching-refs/tags/"*)
    # Like GitHub, by prefix: v0.2.0 also finds v0.2.0-beta.1.
    jq --raw-input --null-input --arg prefix "${2##*/}" \
      '[inputs | split(" ") | select(.[0] | startswith($prefix)) | {ref: "refs/tags/\(.[0])", object: {sha: .[1]}}]' "$STATE/tags" ;;
  "api --paginate repos/owner/component/releases?per_page=100")
    jq --raw-input --null-input '[inputs | split(" ") | {tag_name: .[0], html_url: "https://example.com/\(.[0])"}]' "$STATE/releases"
    # Another page of the answer.
    [ ! -s "$STATE/draft" ] || jq '[.]' "$STATE/draft" ;;
  "api --method DELETE repos/owner/component/releases/5") rm "$STATE/draft" ;;
  "release download "*)
    [ "$*" = "release download $3 --repo owner/component --pattern $7 --output -" ] || { echo "fake gh: $*" >&2; exit 64; }
    cat "$STATE/files/$7" ;;
  "release create "*)
    tag=$3 commit='' flags=''
    [ ! -s "$STATE/draft" ] || { echo "fake gh: a second release for $tag" >&2; exit 64; }
    mkdir -p "$STATE/files"
    shift 3
    while [[ ${1:---} != --* ]]; do cp "$1" "$STATE/files/"; shift; done
    [ ! -e "$STATE/wrong-file" ] || echo wrong >"$STATE/files/release.json"
    while [ $# -gt 0 ]; do
      case $1 in
        --target) commit=$2 ;;
        --prerelease) flags=prerelease ;;
        --title) [ "$2" = "$tag" ] || { echo "fake gh: title $2" >&2; exit 64; } ;;
        --repo) [ "$2" = owner/component ] || { echo "fake gh: repo $2" >&2; exit 64; } ;;
      esac
      shift
    done
    cat >"$STATE/notes"
    [ ! -e "$STATE/wrong-tag" ] || commit=$(cat "$STATE/wrong-tag")
    grep --quiet "^$tag " "$STATE/tags" || echo "$tag $commit" >>"$STATE/tags"
    echo "$tag $flags" >>"$STATE/releases" ;;
  *) echo "fake gh: unexpected: $*" >&2; exit 64 ;;
esac
GH
chmod +x "$work/bin/gh"
export PATH="$work/bin:$PATH"

commit() { git add --all && git commit --quiet --allow-empty --message "$1"; }

# A component at 0.1.0 that has never been released.
start() {
  name=$1
  export STATE=$work/state
  rm -rf "$work/repo" "$STATE"
  mkdir -p "$work/repo/scripts" "$STATE"
  touch "$STATE/title" "$STATE/tags" "$STATE/releases"
  cd "$work/repo"
  git init --quiet --initial-branch=main
  echo 0.1.0 >VERSION
  # shellcheck disable=SC2016
  printf '#!/bin/sh\ncat "$(dirname "$0")/../VERSION"\n' >scripts/version.sh
  chmod +x scripts/version.sh
  printf '# Changelog\n' >CHANGELOG.md
  commit "feat: begin"
}
# Changes the version and adds its section.
prepare() {
  echo "$1" >VERSION
  printf '# Changelog\n\n## %s - 2027-01-02\n\n- News of %s.\n%s' "$1" "$1" "$(tail -n +2 CHANGELOG.md)" >CHANGELOG.md
}

passed=0
# expect ok|fail MODE TEXT: the result, and a part of what it says.
expect() {
  local result=ok output
  output=$("$script" "$2" 2>&1) || result=fail
  if [ "$result" != "$1" ] || [[ $output != *"$3"* ]]; then
    echo "FAILED: $name: expected $1 with '$3', got $result: $output" >&2
    exit 1
  fi
  passed=$((passed + 1))
  echo "ok    $name"
}
nothing_published() {
  [ ! -s "$STATE/releases" ] || { echo "FAILED: $name: published something" >&2; exit 1; }
}
published() { # TAG FLAGS NOTES
  [ "$(cat "$STATE/releases")" = "$1 $2" ] && grep --quiet "^$1 $(git rev-parse HEAD)\$" "$STATE/tags" &&
    [ "$(cat "$STATE/notes")" = "$3" ] || { echo "FAILED: $name: published the wrong thing" >&2; exit 1; }
}

# --- publish ---------------------------------------------------------------

start "publish: a release names the image of its commit"
prepare 0.2.0
commit "chore(release): v0.2.0 (#4)"
IMAGE=ghcr.io/owner/component expect ok publish "v0.2.0 is published"
published v0.2.0 "" $'- News of 0.2.0.\n\nImage: `ghcr.io/owner/component:0.2.0`, digest `sha256:123`'
[ "$(cat "$STATE/images")" = "ghcr.io/owner/component version 0.2.0" ] ||
  { echo "FAILED: $name: $(cat "$STATE/images")" >&2; exit 1; }

start "publish: a release whose commit has no image"
prepare 0.2.0
commit "chore(release): v0.2.0 (#4)"
touch "$STATE/no-image"
IMAGE=ghcr.io/owner/component expect fail publish "there is no image"
nothing_published

start "publish: an ordinary commit names no image"
commit "feat: more (#3)"
IMAGE=ghcr.io/owner/component expect ok publish "skip"
[ ! -e "$STATE/images" ] || { echo "FAILED: $name" >&2; exit 1; }

start "publish: an ordinary commit is skipped"
commit "feat: more (#3)"
expect ok publish "skip"
nothing_published

start "publish: a release"
prepare 0.2.0
commit "chore(release): v0.2.0 (#4)"
expect ok publish "v0.2.0 is published"
published v0.2.0 "" "- News of 0.2.0."

[ ! -e "$STATE/images" ] || { echo "FAILED: $name: named an image without IMAGE" >&2; exit 1; }

name="publish: the same commit again changes nothing"
expect ok publish "already published"
published v0.2.0 "" "- News of 0.2.0."

name="publish: only the section of the version is the text"
prepare 0.2.1
commit "chore(release): v0.2.1 (#5)"
: >"$STATE/releases"
expect ok publish "v0.2.1 is published"
published v0.2.1 "" "- News of 0.2.1."

start "publish: the first release, whose version was there before"
prepare 0.1.0
commit "chore(release): v0.1.0 (#4)"
expect ok publish "v0.1.0 is published"

start "publish: a pre-release is marked"
prepare 0.2.0-beta.1
commit "chore(release): v0.2.0-beta.1 (#4)"
expect ok publish "v0.2.0-beta.1 is published"
published v0.2.0-beta.1 prerelease "- News of 0.2.0-beta.1."

name="publish: the full release after its pre-release"
prepare 0.2.0
commit "chore(release): v0.2.0 (#5)"
: >"$STATE/releases"
expect ok publish "v0.2.0 is published"
published v0.2.0 "" "- News of 0.2.0."

start "publish: a dry run creates nothing"
prepare 0.2.0
commit "chore(release): v0.2.0 (#4)"
DRY_RUN=1 expect ok publish "would publish v0.2.0"
nothing_published

start "publish: a revert is skipped, although 0.1.0 has no tag"
prepare 0.2.0
commit "chore(release): v0.2.0 (#4)"
git revert --no-commit HEAD
commit 'fix: revert "chore(release): v0.2.0 (#4)" (#5)'
expect ok publish "skip"
nothing_published

start "publish: title and sources differ"
prepare 0.2.0
commit "chore(release): v0.3.0 (#4)"
expect fail publish "the sources say 0.2.0"
nothing_published

start "publish: no section in the changelog"
echo 0.2.0 >VERSION
commit "chore(release): v0.2.0 (#4)"
expect fail publish "has no text"
nothing_published

start "publish: a section without text"
echo 0.2.0 >VERSION
printf '# Changelog\n\n## 0.2.0 - 2027-01-02\n\n## 0.1.0 - 2027-01-01\n\n- Old.\n' >CHANGELOG.md
commit "chore(release): v0.2.0 (#4)"
expect fail publish "has no text"

start "publish: the section is older than the commit"
prepare 0.2.0
commit "feat: too early (#4)"
commit "chore(release): v0.2.0 (#5)"
expect fail publish "already had a section"
nothing_published

start "publish: the tag names another commit"
prepare 0.2.0
commit "chore(release): v0.2.0 (#4)"
echo "v0.2.0 $(git rev-parse 'HEAD^1')" >"$STATE/tags"
expect fail publish "already names"
nothing_published

start "publish: run again after a tag without a release"
prepare 0.2.0
commit "chore(release): v0.2.0 (#4)"
echo "v0.2.0 $(git rev-parse HEAD)" >"$STATE/tags"
expect ok publish "v0.2.0 is published"
published v0.2.0 "" "- News of 0.2.0."

for request in matching-refs releases; do
  start "publish: GitHub does not answer about $request"
  prepare 0.2.0
  commit "chore(release): v0.2.0 (#4)"
  echo "$request" >"$STATE/broken"
  expect fail publish ""
  nothing_published
done

start "publish: a draft without a tag"
prepare 0.2.0
commit "chore(release): v0.2.0 (#4)"
echo "v0.2.0 draft" >"$STATE/releases"
expect fail publish "without a tag"

start "publish: the new tag names another commit"
prepare 0.2.0
commit "chore(release): v0.2.0 (#4)"
git rev-parse 'HEAD^1' >"$STATE/wrong-tag"
expect fail publish "after publishing"

start "publish: a heading without a date"
prepare 0.2.0
sed -i 's/ - 2027.*//' CHANGELOG.md
commit "chore(release): v0.2.0 (#4)"
expect fail publish "has no text"
nothing_published

start "publish: only for a push to the default branch"
prepare 0.2.0
commit "chore(release): v0.2.0"
GITHUB_EVENT_NAME=workflow_dispatch expect fail publish "only for a push"
GITHUB_REF=refs/heads/chore/release-0.2.0 expect fail publish "only for a push"
DEFAULT_BRANCH='' expect fail publish "only for a push"
nothing_published

start "publish: a checkout without the parent commit"
prepare 0.2.0
commit "chore(release): v0.2.0 (#4)"
git clone --quiet --depth 1 "file://$PWD" "$work/shallow"
cd "$work/shallow"
expect fail publish "fetch-depth: 2"
echo "feat: more" >"$STATE/title"
expect fail check "fetch-depth: 2"
nothing_published
cd "$work" && rm -rf shallow

# These titles are commands on purpose, to be left alone.
# shellcheck disable=SC2016
for title in 'chore(release): v0.2.0$(touch hacked)' 'chore(release): v0.2.0"; touch hacked; "' \
  'chore(release): 0.2.0' 'chore(release): v0.2' 'chore(release): v0.2.0-dev' 'chore(release)!: v0.2.0'; do
  start "publish: not a release title: $title"
  prepare 0.2.0
  commit "$title"
  expect fail publish "is not 'chore(release): vX.Y.Z'"
  nothing_published
  [ ! -e hacked ] || { echo "FAILED: $name: ran the title" >&2; exit 1; }
done

# --- check -----------------------------------------------------------------

start "check: the version stays"
commit "feat: more"
echo "feat: more" >"$STATE/title"
expect ok check "stays 0.1.0"

start "check: another title changes the version"
prepare 0.2.0
commit "feat: more"
echo "feat: more" >"$STATE/title"
expect fail check "only a pull request 'chore(release): v0.2.0'"

name="check: the same change after the title was corrected"
echo "chore(release): v0.2.0" >"$STATE/title"
expect ok check "releases 0.2.0"

name="check: the version is already published"
echo "v0.2.0 0123" >"$STATE/tags"
expect fail check "already published"

start "check: a release without a section"
echo 0.2.0 >VERSION
commit "wip"
echo "chore(release): v0.2.0" >"$STATE/title"
expect fail check "has no text"

start "check: the revert of a release"
prepare 0.2.0
commit "chore(release): v0.2.0 (#4)"
git revert --no-commit HEAD
commit "wip"
echo 'fix: revert "chore(release): v0.2.0"' >"$STATE/title"
expect ok check "goes back to 0.1.0"

start "check: the revert goes up"
echo 0.9.0 >VERSION
commit "wip"
echo 'fix: revert "chore(release): v0.1.0"' >"$STATE/title"
expect fail check "cannot go up"

start "check: the revert of a release to its pre-release"
prepare 0.2.0-beta.1
commit "chore(release): v0.2.0-beta.1 (#4)"
prepare 0.2.0
commit "chore(release): v0.2.0 (#5)"
git revert --no-commit HEAD
commit "wip"
echo 'fix: revert "chore(release): v0.2.0 (#5)"' >"$STATE/title"
expect ok check "goes back to 0.2.0-beta.1"

start "check: the revert of a pre-release goes up to its release"
prepare 0.2.0-beta.1
commit "chore(release): v0.2.0-beta.1 (#4)"
echo 0.2.0 >VERSION
commit "wip"
echo 'fix: revert "chore(release): v0.2.0-beta.1 (#4)"' >"$STATE/title"
expect fail check "cannot go up"

start "check: the revert of a published release"
prepare 0.2.0
commit "chore(release): v0.2.0 (#4)"
echo "v0.2.0 $(git rev-parse HEAD)" >"$STATE/tags"
git revert --no-commit HEAD
commit "wip"
echo 'fix: revert "chore(release): v0.2.0 (#4)"' >"$STATE/title"
expect fail check "is published"

for title in 'fix: repair' 'fix: revert "chore(release): v0.1.0-beta.1"'; do
  start "check: not the revert of 0.1.0: $title"
  echo 0.0.9 >VERSION
  commit "wip"
  echo "$title" >"$STATE/title"
  expect fail check "only a pull request"
done

start "check: GitHub does not answer about the tag"
prepare 0.2.0
commit "wip"
echo "chore(release): v0.2.0" >"$STATE/title"
echo matching-refs >"$STATE/broken"
expect fail check ""

start "check: the shallow merge commit that GitHub checks out"
git checkout --quiet -b feature
prepare 0.2.0
commit "one"
commit "two"
git checkout --quiet main
commit "feat: meanwhile"
git merge --quiet --no-ff --message "merge" feature
git clone --quiet --depth 2 "file://$PWD" "$work/shallow"
cd "$work/shallow"
git checkout --quiet --detach
echo "feat: more" >"$STATE/title"
expect fail check "only a pull request 'chore(release): v0.2.0'"
cd "$work" && rm -rf shallow

start "check: a version script that reads the current directory"
printf '#!/bin/sh\ncat VERSION\n' >scripts/version.sh
commit "wip"
echo 0.2.0 >VERSION
commit "wip"
echo "feat: more" >"$STATE/title"
expect fail check "only a pull request"

start "check: the target branch has no version script yet"
git rm --quiet -r scripts && commit "without"
git checkout --quiet 'HEAD^1' -- scripts && commit "wip"
echo "ci: publish releases" >"$STATE/title"
expect ok check "no scripts/version.sh"

start "check: files of the version disagree"
printf '#!/bin/sh\necho "versions differ" >&2\nexit 1\n' >scripts/version.sh
commit "wip"
echo "feat: more" >"$STATE/title"
expect fail check "versions differ"

# --- files -------------------------------------------------------------------

export FILES=config/release.json
# A release with a file to attach.
with_file() {
  start "$1"
  mkdir config && echo '{"version": "0.2.0"}' >config/release.json
  prepare 0.2.0
  commit "chore(release): v0.2.0 (#4)"
}
draft() { # COMMIT AUTHOR
  jq --null-input --arg commit "$1" --arg author "$2" '{id: 5, tag_name: "v0.2.0", draft: true,
    html_url: "https://example.com/draft", target_commitish: $commit, author: {login: $author}}' >"$STATE/draft"
}

with_file "files: attached to the release"
expect ok publish "v0.2.0 is published"
published v0.2.0 "" "- News of 0.2.0."
cmp "$STATE/files/release.json" config/release.json
name="files: the same commit again"
expect ok publish "already published"
name="files: another file is attached"
echo other >"$STATE/files/release.json"
expect fail publish "is not the one of this commit"

name="files: the attached file cannot be read"
echo "release download" >"$STATE/broken"
expect fail publish "cannot be downloaded"

with_file "files: the attached file is not the same"
touch "$STATE/wrong-file"
expect fail publish "is not the one of this commit"
with_file "files: there is no such file"
FILES=config/other.json expect fail publish "there is no file"
nothing_published
with_file "files: two of them"
FILES=$'config/release.json\nCHANGELOG.md\n' expect ok publish "v0.2.0 is published"
cmp "$STATE/files/CHANGELOG.md" CHANGELOG.md

with_file "files: a run that was stopped left its draft"
draft "$(git rev-parse HEAD)" "github-actions[bot]"
expect ok publish "v0.2.0 is published"
published v0.2.0 "" "- News of 0.2.0."
with_file "files: the draft of another commit"
draft "$(git rev-parse 'HEAD^1')" "github-actions[bot]"
expect fail publish "without a tag"
nothing_published
with_file "files: the draft of a person"
draft "$(git rev-parse HEAD)" somebody
expect fail publish "without a tag"
nothing_published
with_file "files: a dry run keeps the draft"
draft "$(git rev-parse HEAD)" "github-actions[bot]"
DRY_RUN=1 expect ok publish "would publish"
[ -s "$STATE/draft" ] || { echo "FAILED: $name" >&2; exit 1; }
unset FILES

# --- development versions ----------------------------------------------------

# step ok|fail BEFORE AFTER TEXT [TITLE]
step() {
  start "development: $2 to $3${5:+, $5}"
  echo "$2" >VERSION
  commit "wip"
  echo "$3" >VERSION
  commit "wip"
  echo "${5:-feat: more}" >"$STATE/title"
  printf 'v0.1.0 1\nv0.1.0-beta.1 1\nv0.2.0 1\n' >"$STATE/tags"
  DEVELOPMENT=true expect "$1" check "$4"
}
step ok 0.1.0 0.1.1-dev "goes from 0.1.0 to 0.1.1-dev"
step ok 0.1.0 0.2.0-dev "goes from"
step ok 0.9.0 0.10.0-dev "goes from"
step ok 0.1.1-dev 0.2.0-dev "goes from"
step ok 0.2.0-beta.1 0.2.0-dev "goes from"
step fail 0.1.0 0.1.0-dev "may change the version"
step fail 0.2.0 0.1.1-dev "may change the version"
step fail 0.2.0-dev 0.1.1-dev "may change the version"
step fail 0.1.1-dev 0.1.1 "may change the version"
step fail 0.1.1-dev 0.1.1-beta.1 "may change the version"
step fail 0.1.0 0.1.1-development "may change the version"
step ok 0.1.1-dev 0.1.0 "goes from" 'fix: revert "feat: more (#5)"'
step ok 0.2.0-dev 0.1.1-dev "goes from" 'fix: revert "feat: more (#5)"'
step ok 0.1.0-dev 0.1.0-beta.1 "goes from" 'fix: revert "feat: more (#5)"'
step ok 0.1.1-dev 0.2.0-dev "goes from" 'fix: revert "fix: revert "feat: more""'
step fail 0.1.1-dev 0.0.9 "may change the version" 'fix: revert "feat: more (#5)"'
step fail 0.1.1-dev 0.1.1 "may change the version" 'fix: revert "feat: more (#5)"'
step fail 0.1.1-dev 0.2.0 "may change the version" 'fix: revert "feat: more (#5)"'
step fail 0.1.1 0.1.0 "may change the version" 'fix: revert "feat: more (#5)"'

start "development: not without the input"
echo 0.1.1-dev >VERSION
commit "wip"
echo "feat: more" >"$STATE/title"
expect fail check "only a pull request 'chore(release)"
start "development: never published"
prepare 0.2.0-dev
commit "chore(release): v0.2.0-dev (#4)"
DEVELOPMENT=true expect fail publish "is not 'chore(release): vX.Y.Z'"
nothing_published
start "development: the revert of a pre-release goes back to it"
echo 0.2.0-dev >VERSION
commit "wip"
prepare 0.2.0-beta.1
commit "chore(release): v0.2.0-beta.1 (#4)"
git revert --no-commit HEAD
commit "wip"
echo 'fix: revert "chore(release): v0.2.0-beta.1 (#4)"' >"$STATE/title"
expect ok check "goes back to 0.2.0-dev"

echo "$passed tests passed"
