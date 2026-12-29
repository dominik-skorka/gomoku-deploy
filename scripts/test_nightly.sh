#!/usr/bin/env bash
# Tests nightly.sh on copies of this repository's files, with small components
# of their own, a registry in a container and a fake gh that keeps releases in
# a file.  Nothing is published.
#
#   scripts/test_nightly.sh
set -euo pipefail
cd "$(dirname "$0")/.."

actions=$PWD/actions
. scripts/testing.sh

export GITHUB_REPOSITORY=owner/site GITHUB_RUN_ID=7 GITHUB_OUTPUT=$work/output
export GITHUB_EVENT_NAME=schedule GITHUB_REF=refs/heads/main DEFAULT_BRANCH=main
export STATE=$work/state
mkdir "$work/bin" "$STATE" "$STATE/files"
echo '[]' >"$STATE/releases"
echo 0 >"$STATE/failed"
cat >"$work/bin/gh" <<'GH'
#!/usr/bin/env bash
# State: releases (JSON, as GitHub gives them), failed (runs of this evening),
# asked (the request for them), notes and files/ of the last release.
set -euo pipefail
change() { jq "$@" "$STATE/releases" >"$STATE/new" && mv "$STATE/new" "$STATE/releases"; }
case "$*" in
  "api repos/owner/site/actions/workflows/nightly.yml/runs?"*)
    echo "$2" >"$STATE/asked"
    [ ! -s "$STATE/failed" ] || jq --null-input --argjson count "$(cat "$STATE/failed")" '{total_count: $count}' ;;
  # Two pages of the answer.
  "api --paginate repos/owner/site/releases?per_page=100") jq '.[:1], .[1:]' "$STATE/releases" ;;
  "api --method DELETE repos/owner/site/releases/"*) change --argjson id "${4##*/}" 'map(select(.id != $id))' ;;
  "release create "*)
    [[ "$*" = "release create $3 config/release.json config/config.json "*"/gomoku-${3#v}.yaml --repo owner/site --target "*" --title $3 --notes-file "*" --prerelease --draft" ]] ||
      { echo "fake gh: $*" >&2; exit 64; }
    [ ! -e "$STATE/refused" ] || { echo "HTTP 403" >&2; exit 1; }
    cp "$4" "$5" "$6" "$STATE/files/"
    echo "${10}" >"$STATE/target"
    change --arg tag "$3" '. + [{id: ((map(.id) | max // 98) + 1), tag_name: $tag, draft: true, prerelease: true, author: {login: "github-actions[bot]"}}]' ;;
  "release edit "*)
    [[ "$*" = "release edit $3 --repo owner/site --notes-file "*" --draft=false --prerelease --latest=false" ]] ||
      { echo "fake gh: $*" >&2; exit 64; }
    cp "$7" "$STATE/notes"
    git push --quiet origin "$(cat "$STATE/target"):refs/tags/$3"
    change --arg tag "$3" 'map(if .tag_name == $tag then .draft = false | .published_at = "2027-01-10T21:30:00Z" else . end)' ;;
  "release download "*) cat "$STATE/files/$7" ;;
  *) echo "fake gh: unexpected: $*" >&2; exit 64 ;;
esac
GH
chmod +x "$work/bin/gh"
export PATH="$work/bin:$PATH"

at() { GOMOKU_TEST_NOW=$(date --date="TZ=\"Europe/Warsaw\" $1" +%s) && export GOMOKU_TEST_NOW; }
output_is() { same "$(cat "$GITHUB_OUTPUT" 2>/dev/null)" "$1"; rm -f "$GITHUB_OUTPUT"; }
remote() { git ls-remote origin "$1" | sed 's|.*refs/[a-z]*/||' | sort | paste -sd ' '; }
nightly() { scripts/nightly.sh "$@"; }
# main COMMAND...: a commit on `main`, in the origin too.
main() { "$@" && git add --all && git commit --quiet --allow-empty --message "feat: $*" && git push --quiet origin main; }
# The state of a new run: the newest `main`, with all tags.
checkout() {
  git fetch --quiet --prune --prune-tags --tags origin
  git reset --quiet --hard && git checkout --quiet main && git reset --quiet --hard origin/main
}

cp -R "$actions" .
for component in "${!IMAGE[@]}"; do scripts/pin.sh "$component" v0.10.0 >/dev/null; done
set_manifest '.version = "0.1.0" | .date = "2027-01-01"'
set_changes 0.1.0 2027-01-01
main true
git tag v0.1.0 && git push --quiet origin v0.1.0

# --- due -------------------------------------------------------------------

# due_at TIME DAY: the evening for which a version is wanted then.
due_at() { at "$1" && name="due: $1" && expect ok "$2 needs its version" nightly due && output_is "day=$2"; }
for time in "2027-01-10 12:00" "2027-01-10 21:59" "2027-07-10 21:59"; do
  at "$time" && name="due: not at $time" && expect ok "skip  it is" nightly due && output_is ""
done
due_at "2027-01-10 22:00" 20270110
due_at "2027-07-10 22:00" 20270710
due_at "2027-01-11 00:00" 20270110
due_at "2027-01-11 11:59" 20270110
due_at "2027-01-01 03:00" 20261231
# The nights in which the clocks change.
for time in 00:30 01:30 03:30 11:59; do due_at "2027-03-28 $time" 20270327; done
for time in 00:30 02:30 03:30 11:59; do due_at "2027-10-31 $time" 20271030; done
name="due: failures are counted from 22:00 in Warsaw"
at "2027-07-11 03:00"
nightly due >/dev/null && rm "$GITHUB_OUTPUT"
[[ $(cat "$STATE/asked") == *"event=schedule&status=failure&created=%3E%3D2027-07-10T20:00:00Z&"* ]] || same "$(cat "$STATE/asked")" "since 20:00 UTC"
at "2027-01-10 22:30"
name="due: after one failure"
echo 1 >"$STATE/failed"
expect ok "20270110 needs its version" nightly due
output_is "day=20270110"
name="due: after two failures"
echo 2 >"$STATE/failed"
expect ok "failed 2 times" nightly due
output_is ""
name="due: the runs cannot be read"
: >"$STATE/failed"
expect fail "cannot be read" nightly due
name="due: a rehearsal at any time, for a free number"
at "2027-01-10 15:00"
REHEARSAL=true expect ok "a rehearsal" nightly due
output_is "day=20270111"
echo 0 >"$STATE/failed"

# --- compose ---------------------------------------------------------------

# Only gomoku-web has images of commits after its release.
checkout
head_of_web=${LAST[gomoku-web]}
name="compose: the newest commits that have an image, after a release"
expect ok "gomoku-rs: ${LAST[gomoku-rs]} has no image" nightly compose 20270110
first=$(git rev-parse HEAD)
output_is "commit=$first"$'\n'"version=0.1.1-nightly.20270110"
same "$(remote 'refs/heads/nightly/*')" nightly/20270110-7
same "$(jq --raw-output '[.version, .date, (.components | .gomoku.version, .gomoku.commits_after, .["gomoku-web"].revision, .["gomoku-web"].commits_after)] | join(" ")' config/release.json)" \
  "0.1.1-nightly.20270110 2027-01-10 0.10.0 0 $head_of_web 3"
same "$(git rev-parse HEAD^1) $(remote refs/heads/main)" "$(git rev-parse origin/main) main"
name="check: a nightly version"
expect ok "the website is 0.1.1-nightly.20270110" scripts/check_release.sh
name="check: a nightly version with another date"
set_manifest '.date = "2027-01-09"'
expect fail "is not of '2027-01-09'" scripts/check_release.sh

checkout
name="compose: the same content is the same commit"
GITHUB_RUN_ID=8 expect ok "is on nightly/20270110-8" nightly compose 20270110
output_is "commit=$first"$'\n'"version=0.1.1-nightly.20270110"

checkout
newer=$(commit gomoku-web "without an image")
name="compose: not a commit whose checks have not passed"
expect ok "gomoku-web: $newer has no image" nightly compose 20270110
same "$(git rev-parse HEAD)" "$first"
source_of gomoku-web reset --quiet --hard HEAD^
rm "$GITHUB_OUTPUT"

checkout
name="compose: the registry does not answer"
GOMOKU_TEST_REGISTRY=localhost:1/owner expect fail "the registry does not answer" nightly compose 20270110
checkout
name="compose: not a day"
expect fail "is not a day" nightly compose "20270110;"
name="compose: a release whose tag is not there yet"
git tag --delete v0.1.0 >/dev/null
expect ok "is being released" nightly compose 20270110
output_is ""

# --- publish ---------------------------------------------------------------

edge=$GOMOKU_TEST_REGISTRY/gomoku-edge
# The checked image of the edge of a commit.
edge_of() {
  printf 'FROM scratch\nCOPY file /\n' | docker build --quiet --tag "$edge:sha-$1" --label gomoku.test=release \
    --label "org.opencontainers.image.revision=$1" --file - "$work/context" >/dev/null
  docker push --quiet "$edge:sha-$1" >/dev/null
}
nothing_published() { same "$(jq "map(select(.draft | not)) | length" "$STATE/releases") $(remote 'refs/tags/*')" "0 v0.1.0"; }
checkout
name="publish: not a nightly version"
expect fail "is not a nightly version" nightly publish
nightly compose 20270110 >/dev/null 2>&1 && rm "$GITHUB_OUTPUT"
name="publish: not for a pull request"
GITHUB_EVENT_NAME=pull_request expect fail "only for" nightly publish
name="publish: not on another branch"
GITHUB_REF=refs/heads/feature expect fail "only for" nightly publish
name="publish: without the image of the edge"
expect fail "there is no image" nightly publish
nothing_published
edge_of "$first"
name="publish: GitHub refuses the release"
echo '[]' >"$STATE/releases"
touch "$STATE/refused"
expect fail "HTTP 403" nightly publish
rm "$STATE/refused"
nothing_published
cp compose.yaml "$work/compose.yaml"
for edit in 's|^    labels:|    volumes: ["./config:/srv/other:ro"]\n&|' 's|^      - ./config:.*|&\n      - ./other:/srv/other:ro|'; do
  name="publish: the file that starts it cannot bring another file ($edit)"
  sed -i "$edit" compose.yaml
  expect fail "cannot bring" nightly publish
  cp "$work/compose.yaml" compose.yaml
done
nothing_published
same "$(jq length "$STATE/releases")" 0
name="publish: the workflows of main have changed since"
checkout
mkdir -p .github/workflows
main touch .github/workflows/new.yml
git checkout --quiet "$first"
expect fail "have changed meanwhile" nightly publish
nothing_published
name="publish: something else in the same evening, after two failures"
checkout
main tee config/other.json <<<'{}' >/dev/null
nightly compose 20270110 >/dev/null 2>&1 && rm "$GITHUB_OUTPUT"
[ "$(git rev-parse HEAD)" != "$first" ] || same "$first" "another commit"
first=$(git rev-parse HEAD)
edge_of "$first"
name="publish: stopped runs left their drafts, a person another one"
jq --null-input '[{id: 5, draft: true, tag_name: "v0.1.1-nightly.20270110", author: {login: "github-actions[bot]"}}] |
  . + [.[0] + {id: 6, tag_name: "v0.1.1-nightly.20270109"}, .[0] + {id: 7, tag_name: "v0.2.0"}, .[0] + {id: 8, author: {login: "somebody"}, tag_name: "v0.1.1-nightly.20270108"}]' >"$STATE/releases"
expect ok "v0.1.1-nightly.20270110 is published at $first" nightly publish
same "$(jq --compact-output 'map([.id, .tag_name])' "$STATE/releases")" '[[7,"v0.2.0"],[8,"v0.1.1-nightly.20270108"],[9,"v0.1.1-nightly.20270110"]]'
jq 'map(select(.draft | not))' "$STATE/releases" >"$work/r" && cp "$work/r" "$STATE/releases"
same "$(git ls-remote origin refs/tags/v0.1.1-nightly.20270110 | cut -f 1)" "$first"
cmp config/release.json "$STATE/files/release.json"
digest=$(docker buildx imagetools inspect --format '{{.Manifest.Digest}}' "$edge:0.1.1-nightly.20270110")
cat >"$work/expected" <<END
The newest checked state of all components, made automatically for tests. It is deleted after about 7 days.

To start it with Docker, at http://localhost:8080:

\`\`\`bash
curl -fLO https://github.com/owner/site/releases/download/v0.1.1-nightly.20270110/gomoku-0.1.1-nightly.20270110.yaml
docker compose -f gomoku-0.1.1-nightly.20270110.yaml up -d
\`\`\`

Changed since v0.1.0: [gomoku-web](https://github.com/owner/gomoku-web/compare/${FULL[gomoku-web]}...$head_of_web) [site](https://github.com/owner/site/compare/$(git rev-parse v0.1.0)...$(git rev-parse HEAD^1))

## Since v0.1.0

### gomoku-web

- gomoku-web: more
- gomoku-web: more
- gomoku-web: more

### site

- feat: tee config/other.json
- feat: touch .github/workflows/new.yml

Image: \`$edge:0.1.1-nightly.20270110\`, digest \`$digest\`
END
diff "$work/expected" "$STATE/notes"
name="publish: the attached file starts this version, without files of this repository"
mkdir "$work/alone"
cp "$STATE/files/gomoku-0.1.1-nightly.20270110.yaml" "$work/alone"
alone() { (cd "$work/alone" && docker compose --file gomoku-0.1.1-nightly.20270110.yaml config --format json); }
same "$(alone | jq --raw-output '.services | del(.autoheal)[].image' | sort)" \
  "$({ jq --raw-output '.components[].image' config/release.json && echo "$edge@$digest"; } | sort)"
same "$(alone | jq --compact-output '[.services[].image | contains("@sha256:")] | unique')" "[true]"
same "$(alone | jq --raw-output '[.services[].volumes // [] | .[].source] | join(" ")')" /var/run/docker.sock
same "$(HTTP_PORT=8090 alone | jq --raw-output '.services.edge.ports[].published')" 8090
name="publish: again"
expect fail "is already published" nightly publish
name="due: the evening has its version"
at "2027-01-10 23:30"
expect ok "20270110 has its version" nightly due
output_is ""

# --- the next evenings -------------------------------------------------------

checkout
name="compose: nothing has changed since the last nightly version"
expect ok "nothing has changed since v0.1.1-nightly.20270110" nightly compose 20270111
output_is ""
same "$(remote 'refs/heads/nightly/20270111*')" ""
checkout
name="compose: a rehearsal without a change"
REHEARSAL=true expect ok "is on nightly/20270112-7" nightly compose 20270112
rm "$GITHUB_OUTPUT"
checkout
main touch NEWS.md
name="compose: only documentation has changed"
expect ok "nothing has changed" nightly compose 20270111
checkout
set_manifest '.version = "0.2.0-dev" | .date = null'
main tee config/config.json <<<'{"new": "level"}' >/dev/null
newest_web=$(source_of gomoku-web commit --quiet --allow-empty --message "fix: ask @someone (#12)" && source_of gomoku-web rev-parse HEAD)
publish gomoku-web "$newest_web"
name="compose: another level, in the version of main"
expect ok "v0.2.0-nightly.20270111 is on" nightly compose 20270111
rm "$GITHUB_OUTPUT"
name="publish: what is new since the last one"
second=$(git rev-parse HEAD)
edge_of "$second"
expect ok "v0.2.0-nightly.20270111 is published" nightly publish
says() { grep --quiet --fixed-strings -- "$1" "$STATE/notes" || same "$(cat "$STATE/notes")" "$1"; }
says "Changed since v0.1.1-nightly.20270110: [gomoku-web](https://github.com/owner/gomoku-web/compare/$head_of_web...$newest_web) [site](https://github.com/owner/site/compare/$(git rev-parse v0.1.1-nightly.20270110^)...$(git rev-parse origin/main))"
says '- fix: ask @<!-- -->someone (owner/gomoku-web#12)'
says '### site'

checkout
name="compose: a release after 22:00, and that evening's version made on it"
GIT_COMMITTER_DATE=2027-01-12T22:30:00Z main true
git tag v0.1.2 && git push --quiet origin v0.1.2
nightly compose 20270112 >/dev/null 2>&1 || true
git push --quiet origin HEAD:refs/tags/v0.2.0-nightly.20270112
checkout
expect ok "nothing has changed since v0.2.0-nightly.20270112" nightly compose 20270113
git push --quiet origin :refs/tags/v0.1.2 :refs/tags/v0.2.0-nightly.20270112

# --- clean -----------------------------------------------------------------

# published TAG TIME [PRERELEASE]: a release with its tag.
published() {
  id=$((${id:-100} + 1))
  [ "$1" = v0.1.0 ] || git push --quiet origin "origin/main:refs/tags/$1"
  jq --argjson id "$id" --arg tag "$1" --arg time "$2" --argjson prerelease "${3:-true}" \
    '. + [{id: $id, tag_name: $tag, draft: false, prerelease: $prerelease, published_at: $time}]' "$STATE/releases" >"$work/r" && cp "$work/r" "$STATE/releases"
}
tags() { remote 'refs/tags/*'; }
names() { jq --raw-output 'map(.tag_name) | sort | join(" ")' "$STATE/releases"; }
published v0.1.0 2027-01-01T10:00:00Z false
published v0.2.0-beta.1 2027-01-02T10:00:00Z
published v0.2.0-rc.20270101 2027-01-02T10:00:00Z
published v0.1.1-nightly.20270103 2027-01-03T21:00:00Z
published v0.1.1-nightly.20270104 2027-01-04T21:00:00Z
git push --quiet origin origin/main:refs/tags/v0.1.1-nightly.2027010 origin/main:refs/tags/v0.1.1-nightly.20270101-x \
  origin/main:refs/tags/v0.1.1-nightly.20270102 origin/main:refs/heads/nightly/mine
others="v0.1.0 v0.1.1-nightly.20270101-x v0.1.1-nightly.2027010 v0.1.1-nightly.20270110 v0.2.0-beta.1 v0.2.0-nightly.20270111 v0.2.0-rc.20270101"
sorted() { tr ' ' '\n' <<<"$*" | sort | paste -sd ' '; }
all=$(tags)

name="clean: a rehearsal deletes only the temporary branches"
REHEARSAL=true expect ok "deleted the branch nightly/20270110-7" nightly clean 20270111
same "$(remote 'refs/heads/*')" "main nightly/mine"
same "$(tags)" "$all"
name="clean: not on another branch"
GITHUB_REF=refs/heads/feature expect fail "only for" nightly clean 20270111
name="clean: only versions of more than 7 days, also one whose release is gone"
expect ok "deleted v0.1.1-nightly.20270103" nightly clean 20270111
same "$(tags)" "$(sorted "$others" v0.1.1-nightly.20270104)"
same "$(names)" "$(sorted v0.1.0 v0.1.1-nightly.20270104 v0.1.1-nightly.20270110 v0.2.0-beta.1 v0.2.0-nightly.20270111 v0.2.0-rc.20270101)"
name="clean: the newest one stays, however old"
expect ok "v0.2.0-nightly.20270111 stays" nightly clean 20270301
same "$(tags)" "$(sorted v0.1.0 v0.1.1-nightly.20270101-x v0.1.1-nightly.2027010 v0.2.0-beta.1 v0.2.0-nightly.20270111 v0.2.0-rc.20270101)"
name="clean: a pre-release after it is no reason to delete it"
published v0.2.0-beta.2 2027-02-01T10:00:00Z
expect ok "v0.2.0-nightly.20270111 stays" nightly clean 20270301
name="clean: nightly versions that are no pre-release"
published v0.2.0 2027-02-02T10:00:00Z false
cp "$STATE/releases" "$work/followed"
jq 'map(if .tag_name == "v0.2.0-nightly.20270111" then .prerelease = false else . end)' "$work/followed" >"$STATE/releases"
expect fail "is not a pre-release" nightly clean 20270301
cp "$work/followed" "$STATE/releases"
name="clean: the newest one goes after a full release"
expect ok "deleted v0.2.0-nightly.20270111" nightly clean 20270301
same "$(tags)" "$(sorted v0.1.0 v0.1.1-nightly.20270101-x v0.1.1-nightly.2027010 v0.2.0 v0.2.0-beta.1 v0.2.0-beta.2 v0.2.0-rc.20270101)"
name="clean: without a nightly version"
expect ok "" nightly clean 20270301
name="the images stay"
docker buildx imagetools inspect "$edge:0.1.1-nightly.20270110" >/dev/null

echo "ok    $passed checks"
