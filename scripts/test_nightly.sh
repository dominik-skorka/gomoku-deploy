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
# check_of COMMIT CONCLUSION...: what GitHub says about `publish-image` of it;
# there is no such check of the others.
check_of() { echo "$1" >"$STATE/checked-commit" && shift && jq --null-input '{check_runs: ($ARGS.positional | map({name: "publish-image", conclusion: (if . == "" then null else . end)}))}' --args "$@" >"$STATE/checks"; }
check_of none
export GOMOKU_TEST_PAUSE=0
cat >"$work/bin/gh" <<'GH'
#!/usr/bin/env bash
# State: releases (JSON, as GitHub gives them), failed (runs of this evening),
# asked (the request for them), notes and files/ of the last release,
# checks (what GitHub says about `publish-image` of the commit in checked-commit).
set -euo pipefail
change() { jq "$@" "$STATE/releases" >"$STATE/new" && mv "$STATE/new" "$STATE/releases"; }
case "$*" in
  "api repos/owner/site/actions/workflows/nightly.yml/runs?"*)
    echo "$2" >"$STATE/asked"
    [ ! -s "$STATE/failed" ] || jq --null-input --argjson count "$(cat "$STATE/failed")" '{total_count: $count}' ;;
  "api repos/owner/gomoku"*"/commits/"*"/check-runs?check_name=publish-image&filter=all")
    echo "$2" >>"$STATE/checked"
    [[ $2 == *"/$(cat "$STATE/checked-commit")/"* ]] || { echo '{"check_runs": []}' && exit; }
    [ -s "$STATE/checks" ] || { echo "HTTP 502" >&2; exit 1; }
    cat "$STATE/checks" ;;
  # Two pages of the answer.
  "api --paginate repos/owner/site/releases?per_page=100") jq '.[:1], .[1:]' "$STATE/releases" ;;
  "api --method DELETE repos/owner/site/releases/"*) change --argjson id "${4##*/}" 'map(select(.id != $id))' ;;
  "release create "*)
    [[ "$*" = "release create $3 config/release.json config/config.json config/levels-v1.json "*"/gomoku-${3#v}.yaml --repo owner/site --target "*" --title $3 --notes-file "*" --prerelease --draft" ]] ||
      { echo "fake gh: $*" >&2; exit 64; }
    [ ! -e "$STATE/refused" ] || { echo "HTTP 403" >&2; exit 1; }
    cp "$4" "$5" "$6" "$7" "$STATE/files/"
    echo "${11}" >"$STATE/target"
    change --arg tag "$3" '. + [{id: ((map(.id) | max // 98) + 1), tag_name: $tag, draft: true, prerelease: true, author: {login: "github-actions[bot]"}}]' ;;
  "release edit "*)
    [ ! -e "$STATE/no-edit" ] || { echo "HTTP 502" >&2; exit 1; }
    [[ "$*" = "release edit $3 --repo owner/site --notes-file "*" --draft=false --prerelease --latest=false" ]] ||
      { echo "fake gh: $*" >&2; exit 64; }
    cp "$7" "$STATE/notes"
    git push --quiet origin "$(cat "$STATE/target"):refs/tags/$3"
    change --arg tag "$3" 'map(if .tag_name == $tag then .draft = false | .published_at = "2027-01-10T21:30:00Z" else . end)' ;;
  "release download "*) cat "$STATE/files/$7" ;;
  *) echo "fake gh: unexpected: $*" >&2; exit 64 ;;
esac
GH
# The real docker, but the registry hides the image of the commit in `hidden`
# as many times as `times` says.
cat >"$work/bin/docker" <<DOCKER
#!/usr/bin/env bash
if [[ -s \$STATE/hidden && "\$*" == "buildx imagetools inspect --raw "*":sha-\$(cat "\$STATE/hidden")" ]] && [ "\$(cat "\$STATE/times")" -gt 0 ]; then
  echo \$((\$(cat "\$STATE/times") - 1)) >"\$STATE/times"
  echo "ERROR: \${!#}: not found" >&2
  exit 1
fi
exec $(command -v docker) "\$@"
DOCKER
chmod +x "$work/bin/gh" "$work/bin/docker"
export PATH="$work/bin:$PATH"

at() { GOMOKU_TEST_NOW=$(date --date="TZ=\"Europe/Warsaw\" $1" +%s) && export GOMOKU_TEST_NOW; }
output_is() { same "$(cat "$GITHUB_OUTPUT" 2>/dev/null)" "$1"; rm -f "$GITHUB_OUTPUT"; }
remote() { git ls-remote origin "$1" | sed 's|.*refs/[a-z]*/||' | sort | paste -sd ' '; }
nightly() { scripts/nightly.sh "$@"; }
snapshot() { KIND=snapshot scripts/nightly.sh "$@"; }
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
name="due: by hand after two failures"
GITHUB_EVENT_NAME=workflow_dispatch expect ok "20270110 needs its version, asked for by hand" nightly due
output_is "day=20270110"
name="due: by hand in the afternoon, for the evening before"
at "2027-01-10 16:59"
GITHUB_EVENT_NAME=workflow_dispatch expect ok "20270109 needs its version, asked for by hand" nightly due
output_is "day=20270109"
at "2027-01-10 22:30"
name="due: the runs cannot be read"
: >"$STATE/failed"
expect fail "cannot be read" nightly due
name="due: a rehearsal at any time"
at "2027-01-10 15:00"
REHEARSAL=true expect ok "a rehearsal" nightly due
output_is "day=20270110"
echo 0 >"$STATE/failed"

# --- compose ---------------------------------------------------------------

at "2027-01-10 22:13"
# Only gomoku-web has images of commits after its release.
checkout
head_of_web=${LAST[gomoku-web]}
name="compose: the newest commits that have an image, after a release"
expect ok "gomoku-rs: ${LAST[gomoku-rs]} has no image" nightly compose
first=$(git rev-parse HEAD)
output_is "commit=$first"$'\n'"version=0.1.1-nightly.20270110T2213"
same "$(remote 'refs/heads/nightly/*')" nightly/20270110T2213-7
same "$(jq --raw-output '[.version, .date, (.components | .["gomoku-rs"].version, .["gomoku-rs"].commits_after, .["gomoku-web"].revision, .["gomoku-web"].commits_after)] | join(" ")' config/release.json)" \
  "0.1.1-nightly.20270110T2213 2027-01-10 0.10.0 0 $head_of_web 3"
same "$(git rev-parse HEAD^1) $(remote refs/heads/main)" "$(git rev-parse origin/main) main"
name="check: a nightly version"
expect ok "the website is 0.1.1-nightly.20270110T2213" scripts/check_release.sh
name="compose: an entry of its own in the changes, before those of the release"
same "$(jq --compact-output '.versions[] | [.version, .date, .changes.en[0], .changes.pl]' config/changelog.json)" \
  '["0.1.1-nightly.20270110T2213","2027-01-10","Nothing new for players.",null]'$'\n''["0.1.0","2027-01-01","News.",["Nowość."]]'
name="check: a nightly version with another date"
set_manifest '.date = "2027-01-09"'
expect fail "is not of '2027-01-09'" scripts/check_release.sh
set_manifest '.date = "2027-01-10"'
name="check: a nightly version without its changes"
edit_changes 'del(.versions[0])'
expect fail "needs the changes of 0.1.1-nightly.20270110T2213, 2027-01-10, in English" scripts/check_release.sh
name="check: changes of a nightly version in another one"
git checkout --quiet -- config/changelog.json
set_manifest '.version = "0.1.1-dev" | .date = null'
expect fail "has no version X.Y.Z" scripts/check_release.sh

checkout
name="compose: a second try in the evening has a number of its own"
at "2027-01-10 23:05"
GITHUB_RUN_ID=8 expect ok "v0.1.1-nightly.20270110T2305 is on nightly/20270110T2305-8" nightly compose
[ "$(git rev-parse HEAD)" != "$first" ] || same "$first" "another commit"
rm "$GITHUB_OUTPUT"
at "2027-01-10 22:13"

checkout
newer=$(commit gomoku-web "without an image")
name="compose: not a commit whose checks have not passed"
expect ok "gomoku-web: $newer has no image" nightly compose
same "$(git rev-parse HEAD)" "$first"
for conclusion in failure skipped cancelled ""; do
  checkout
  name="compose: not a commit whose check is '$conclusion'"
  check_of "$newer" "$conclusion"
  expect ok "gomoku-web: $newer has no image" nightly compose
  same "$(git rev-parse HEAD)" "$first"
done
check_of none
source_of gomoku-web reset --quiet --hard HEAD^
rm "$GITHUB_OUTPUT"

# The registry sometimes says "not found" for an image that exists (#114).
echo "$head_of_web" >"$STATE/hidden"
checkout
name="compose: the registry hides a published image for a while"
echo 5 >"$STATE/times" && check_of "$head_of_web" failure success && rm -f "$STATE/checked"
expect ok "gomoku-web: the registry does not show the image of $head_of_web yet" nightly compose
same "$(git rev-parse HEAD)" "$first"
same "$(grep --count --fixed-strings "repos/owner/gomoku-web/commits/$head_of_web/" "$STATE/checked")" 1
rm "$GITHUB_OUTPUT"
checkout
before=$(remote 'refs/heads/nightly/*')
name="compose: the registry goes on hiding a published image"
echo 6 >"$STATE/times"
GITHUB_RUN_ID=9 expect fail "gomoku-web: the registry does not show the image of $head_of_web, which its CI has published" nightly compose
output_is ""
same "$(remote 'refs/heads/nightly/*')" "$before"
checkout
name="compose: no image, and GitHub does not answer"
echo 1 >"$STATE/times" && : >"$STATE/checks"
GITHUB_RUN_ID=9 expect fail "gomoku-web: the checks of $head_of_web cannot be read" nightly compose
output_is ""
same "$(remote 'refs/heads/nightly/*')" "$before"
rm "$STATE/hidden" && check_of none

checkout
name="compose: the registry does not answer"
GOMOKU_TEST_REGISTRY=localhost:1/owner expect fail "the registry does not answer" nightly compose
checkout
name="compose: a release whose tag is not there yet"
git tag --delete v0.1.0 >/dev/null
expect ok "is being released" nightly compose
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
nightly compose >/dev/null 2>&1 && rm "$GITHUB_OUTPUT"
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
name="publish: GitHub fails after the image got its number"
checkout
nightly compose >/dev/null 2>&1 && rm "$GITHUB_OUTPUT"
numbered=$(git rev-parse HEAD)
edge_of "$numbered"
touch "$STATE/no-edit"
expect fail "HTTP 502" nightly publish
rm "$STATE/no-edit"
docker buildx imagetools inspect "$edge:0.1.1-nightly.20270110T2213" >/dev/null
nothing_published
name="publish: something else in the same evening, after two failures"
at "2027-01-10 23:13"
checkout
main tee config/other.json <<<'{}' >/dev/null
nightly compose >/dev/null 2>&1 && rm "$GITHUB_OUTPUT"
[ "$(git rev-parse HEAD)" != "$first" ] || same "$first" "another commit"
first=$(git rev-parse HEAD)
edge_of "$first"
name="publish: stopped runs left their drafts, a person another one"
jq --null-input '[{id: 5, draft: true, tag_name: "v0.1.1-nightly.20270110T2313", author: {login: "github-actions[bot]"}}] |
  . + [.[0] + {id: 6, tag_name: "v0.1.1-nightly.20270109"}, .[0] + {id: 7, tag_name: "v0.2.0"}, .[0] + {id: 8, author: {login: "somebody"}, tag_name: "v0.1.1-nightly.20270108"}]' >"$STATE/releases"
expect ok "v0.1.1-nightly.20270110T2313 is published at $first" nightly publish
same "$(jq --compact-output 'map([.id, .tag_name])' "$STATE/releases")" '[[7,"v0.2.0"],[8,"v0.1.1-nightly.20270108"],[9,"v0.1.1-nightly.20270110T2313"]]'
jq 'map(select(.draft | not))' "$STATE/releases" >"$work/r" && cp "$work/r" "$STATE/releases"
same "$(git ls-remote origin refs/tags/v0.1.1-nightly.20270110T2313 | cut -f 1)" "$first"
cmp config/release.json "$STATE/files/release.json"
digest=$(docker buildx imagetools inspect --format '{{.Manifest.Digest}}' "$edge:0.1.1-nightly.20270110T2313")
cat >"$work/expected" <<END
The newest checked state of all components, made automatically for tests. It is deleted after about 7 days.

To start it with Docker, at http://localhost:8080:

\`\`\`bash
curl -fLO https://github.com/owner/site/releases/download/v0.1.1-nightly.20270110T2313/gomoku-0.1.1-nightly.20270110T2313.yaml
docker compose -f gomoku-0.1.1-nightly.20270110T2313.yaml up -d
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

Image: \`$edge:0.1.1-nightly.20270110T2313\`, digest \`$digest\`
END
diff "$work/expected" "$STATE/notes"
name="publish: the attached file starts this version, without files of this repository"
mkdir "$work/alone"
cp "$STATE/files/gomoku-0.1.1-nightly.20270110T2313.yaml" "$work/alone"
alone() { (cd "$work/alone" && docker compose --file gomoku-0.1.1-nightly.20270110T2313.yaml config --format json); }
same "$(alone | jq --raw-output '.services | del(.autoheal)[].image' | sort)" \
  "$({ jq --raw-output '.components[].image' config/release.json && echo "$edge@$digest"; } | sort)"
same "$(alone | jq --compact-output '[.services[].image | contains("@sha256:")] | unique')" "[true]"
same "$(alone | jq --raw-output '[.services[].volumes // [] | .[].source] | join(" ")')" /var/run/docker.sock
same "$(HTTP_PORT=8090 alone | jq --raw-output '.services.edge.ports[].published')" 8090
name="publish: again"
expect fail "is already published" nightly publish
name="publish: a failed job is run again after a later run has published"
checkout
git checkout --quiet "$numbered"
expect fail "this evening has its version: v0.1.1-nightly.20270110T2313" nightly publish
checkout
name="due: the evening has its version"
at "2027-01-10 23:30"
expect ok "20270110 has its version" nightly due
output_is ""
name="due: by hand in the afternoon after it, while the evening has its version"
at "2027-01-11 16:59"
GITHUB_EVENT_NAME=workflow_dispatch expect ok "20270110 has its version" nightly due
output_is ""
name="due: one version of the first form, with the day alone"
git push --quiet origin origin/main:refs/tags/v0.1.1-nightly.20261230
at "2026-12-31 01:00"
expect ok "20261230 has its version" nightly due
due_at "2026-12-31 22:00" 20261231
due_at "2026-12-30 01:00" 20261229
git push --quiet origin :refs/tags/v0.1.1-nightly.20261230

# --- the next evenings -------------------------------------------------------

at "2027-01-11 22:13"
checkout
name="compose: nothing has changed since the last nightly version"
expect ok "nothing has changed since v0.1.1-nightly.20270110T2313" nightly compose
output_is ""
same "$(remote 'refs/heads/nightly/20270111T*')" ""
checkout
name="compose: a rehearsal without a change"
REHEARSAL=true expect ok "is on nightly/20270111T2213-7" nightly compose
rm "$GITHUB_OUTPUT"
checkout
main touch NEWS.md
name="compose: only documentation has changed"
expect ok "nothing has changed" nightly compose
checkout
name="compose: only the changes that the page shows have changed"
set_changes 0.1.0 2027-01-01
edit_changes '.versions[0].changes.en = ["Better news."]'
main true
GITHUB_RUN_ID=9 expect ok "is on nightly/20270111T2213-9" nightly compose
rm "$GITHUB_OUTPUT"
checkout
set_manifest '.version = "0.2.0-dev" | .date = null'
main tee config/config.json <<<'{"new": "level"}' >/dev/null
for title in "docs: not for players (#10)" "feat(board)!: über board (#11)" "chore: feat: neither" "fix: ask @someone (#12)"; do
  source_of gomoku-web commit --quiet --allow-empty --message "$title"
done
newest_web=$(source_of gomoku-web rev-parse HEAD)
publish gomoku-web "$newest_web"
name="compose: another level, in the version of main, after midnight"
at "2027-01-12 00:13"
expect ok "v0.2.0-nightly.20270112T0013 is on" nightly compose
rm "$GITHUB_OUTPUT"
name="compose: the features and fixes since the release, not the entry of the last nightly version"
same "$(jq --compact-output '[.versions[] | .version, .changes.en]' config/changelog.json)" \
  '["0.2.0-nightly.20270112T0013",["Ask @someone","Über board"],"0.1.0",["Better news."]]'
name="publish: what is new since the last one"
second=$(git rev-parse HEAD)
edge_of "$second"
expect ok "v0.2.0-nightly.20270112T0013 is published" nightly publish
says() { grep --quiet --fixed-strings -- "$1" "$STATE/notes" || same "$(cat "$STATE/notes")" "$1"; }
says "Changed since v0.1.1-nightly.20270110T2313: [gomoku-web](https://github.com/owner/gomoku-web/compare/$head_of_web...$newest_web) [site](https://github.com/owner/site/compare/$(git rev-parse v0.1.1-nightly.20270110T2313^)...$(git rev-parse origin/main))"
says '- fix: ask @<!-- -->someone (owner/gomoku-web#12)'
says '### site'

name="due: the evening has the version composed after midnight, the next one has none"
at "2027-01-12 01:00"
expect ok "20270111 has its version" nightly due
output_is ""
due_at "2027-01-12 22:00" 20270112

checkout
at "2027-01-12 23:35"
name="compose: a release after 22:00, and that evening's version made on it"
GIT_COMMITTER_DATE=2027-01-12T22:30:00Z main true
git tag v0.1.2 && git push --quiet origin v0.1.2
nightly compose >/dev/null 2>&1 || true
git push --quiet origin HEAD:refs/tags/v0.2.0-nightly.20270112T2335
checkout
at "2027-01-13 22:13"
expect ok "nothing has changed since v0.2.0-nightly.20270112T2335" nightly compose
git push --quiet origin :refs/tags/v0.1.2 :refs/tags/v0.2.0-nightly.20270112T2335

# --- snapshots ---------------------------------------------------------------

rm -f "$GITHUB_OUTPUT"
export GITHUB_EVENT_NAME=workflow_dispatch
name="another kind of version"
KIND=weekly expect fail "KIND is nightly or snapshot" nightly due
name="snapshot due: at any time, also after failures"
echo 2 >"$STATE/failed"
at "2027-01-13 15:00"
expect ok "a snapshot, asked for by hand" snapshot due
output_is "day=20270113"
echo 0 >"$STATE/failed"
name="snapshot compose: although nothing has changed since the nightly version"
at "2027-01-13 15:01"
checkout
expect ok "v0.2.0-snapshot.20270113T1501 is on snapshot/20270113T1501-7" snapshot compose
third=$(git rev-parse HEAD)
output_is "commit=$third"$'\n'"version=0.2.0-snapshot.20270113T1501"
same "$(git log -1 --format=%s)" "chore(snapshot): v0.2.0-snapshot.20270113T1501"
name="snapshot check: its version, date and changes"
expect ok "the website is 0.2.0-snapshot.20270113T1501" scripts/check_release.sh
set_manifest '.date = "2027-01-12"'
expect fail "is not of '2027-01-12'" scripts/check_release.sh
git checkout --quiet -- config/release.json
edit_changes 'del(.versions[0])'
expect fail "needs the changes of 0.2.0-snapshot.20270113T1501" scripts/check_release.sh
git checkout --quiet -- config/changelog.json
name="snapshot publish: each kind only its own versions"
edge_of "$third"
expect fail "is not a nightly version" nightly publish
name="snapshot publish: not on another branch"
GITHUB_REF=refs/heads/feature expect fail "only for" snapshot publish
name="snapshot publish: the draft of a nightly run that is still going stays"
cp "$STATE/releases" "$work/before"
jq '. + [{id: 50, draft: true, tag_name: "v0.2.0-nightly.20270113T1500", author: {login: "github-actions[bot]"}},
  {id: 51, draft: true, tag_name: "v0.2.0-snapshot.20270113T1400", author: {login: "github-actions[bot]"}}]' "$work/before" >"$STATE/releases"
expect ok "v0.2.0-snapshot.20270113T1501 is published at $third" snapshot publish
same "$(jq --compact-output '[.[] | select(.draft) | .id]' "$STATE/releases")" "[50]"
cp "$work/before" "$STATE/releases"
says "made on demand for tests. It is deleted after about 7 days."
says "docker compose -f gomoku-0.2.0-snapshot.20270113T1501.yaml up -d"
says "Changed since v0.2.0-nightly.20270112T0013: "
name="snapshot publish: again"
expect fail "is already published" snapshot publish
name="snapshot: a second one on the same day, compared with the first"
at "2027-01-13 15:30"
checkout
main touch config/another.json
expect ok "v0.2.0-snapshot.20270113T1530 is on" snapshot compose
fourth=$(git rev-parse HEAD)
edge_of "$fourth"
expect ok "v0.2.0-snapshot.20270113T1530 is published" snapshot publish
says "Changed since v0.2.0-snapshot.20270113T1501: [site](https://github.com/owner/site/compare/$(git rev-parse "$third^")...$(git rev-parse "$fourth^"))"
rm "$GITHUB_OUTPUT"
export GITHUB_EVENT_NAME=schedule
name="snapshot: the evening after it still needs its nightly version"
due_at "2027-01-13 22:13" 20270113
name="snapshot: what it has already is new for the nightly version"
checkout
expect ok "v0.2.0-nightly.20270113T2213 is on" nightly compose
name="snapshot: the nightly version is compared with the nightly one before"
edge_of "$(git rev-parse HEAD)"
expect ok "v0.2.0-nightly.20270113T2213 is published" nightly publish
says "Changed since v0.2.0-nightly.20270112T0013: [site]"
rm "$GITHUB_OUTPUT"
name="snapshot compose: a release whose tag is not there yet is an error"
checkout
set_manifest '.version = "0.3.0" | .date = "2027-01-13"'
git commit --quiet --all --message "release"
expect fail "is being released" snapshot compose
checkout
name="snapshot clean: only its own temporary branches"
git push --quiet origin origin/main:refs/heads/nightly/20270113T2213-99
REHEARSAL=true expect ok "deleted the branch snapshot/20270113T1501-7" snapshot clean
same "$(remote 'refs/heads/snapshot/*')" ""
[[ $(remote 'refs/heads/nightly/*') == *20270113T2213-99* ]] || same "$(remote 'refs/heads/nightly/*')" "20270113T2213-99"
name="snapshot clean: both kinds clean the old ones of both, the newest of each stays"
cp "$STATE/releases" "$work/before"
at "2027-02-01 15:00"
expect ok "deleted v0.2.0-snapshot.20270113T1501" snapshot clean
same "$(remote 'refs/tags/v*-snapshot.*') $(remote 'refs/tags/v*-nightly.*')" "v0.2.0-snapshot.20270113T1530 v0.2.0-nightly.20270113T2213"
name="snapshot clean: by a nightly run, the newest one goes after a full release"
jq '. + [{id: 60, tag_name: "v0.2.0", draft: false, prerelease: false, published_at: "2027-01-20T10:00:00Z"}]' "$STATE/releases" >"$work/r" && cp "$work/r" "$STATE/releases"
expect ok "deleted v0.2.0-snapshot.20270113T1530" nightly clean
same "$(remote 'refs/tags/*')" "v0.1.0"
# The state from before the snapshots, for the tests of the nightly versions.
jq 'map(select(.tag_name | test("snapshot|20270113") | not))' "$work/before" >"$STATE/releases"
git push --quiet origin "$first:refs/tags/v0.1.1-nightly.20270110T2313" "$second:refs/tags/v0.2.0-nightly.20270112T0013"
git push --quiet origin origin/main:refs/heads/nightly/20270110T2213-7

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
others="v0.1.0 v0.1.1-nightly.20270101-x v0.1.1-nightly.2027010 v0.1.1-nightly.20270110T2313 v0.2.0-beta.1 v0.2.0-nightly.20270112T0013 v0.2.0-rc.20270101"
sorted() { tr ' ' '\n' <<<"$*" | sort | paste -sd ' '; }
all=$(tags)

at "2027-01-11 23:30"
name="clean: a rehearsal deletes only the temporary branches"
REHEARSAL=true expect ok "deleted the branch nightly/20270110T2213-7" nightly clean
same "$(remote 'refs/heads/*')" "main nightly/mine"
same "$(tags)" "$all"
name="clean: not on another branch"
GITHUB_REF=refs/heads/feature expect fail "only for" nightly clean
name="clean: only versions of more than 7 days, also one whose release is gone"
expect ok "deleted v0.1.1-nightly.20270103" nightly clean
same "$(tags)" "$(sorted "$others" v0.1.1-nightly.20270104)"
same "$(names)" "$(sorted v0.1.0 v0.1.1-nightly.20270104 v0.1.1-nightly.20270110T2313 v0.2.0-beta.1 v0.2.0-nightly.20270112T0013 v0.2.0-rc.20270101)"
at "2027-03-01 22:30"
name="clean: the newest one stays, however old"
expect ok "v0.2.0-nightly.20270112T0013 stays" nightly clean
same "$(tags)" "$(sorted v0.1.0 v0.1.1-nightly.20270101-x v0.1.1-nightly.2027010 v0.2.0-beta.1 v0.2.0-nightly.20270112T0013 v0.2.0-rc.20270101)"
name="clean: a pre-release after it is no reason to delete it"
published v0.2.0-beta.2 2027-02-01T10:00:00Z
expect ok "v0.2.0-nightly.20270112T0013 stays" nightly clean
name="clean: nightly versions that are no pre-release"
published v0.2.0 2027-02-02T10:00:00Z false
cp "$STATE/releases" "$work/followed"
jq 'map(if .tag_name == "v0.2.0-nightly.20270112T0013" then .prerelease = false else . end)' "$work/followed" >"$STATE/releases"
expect fail "is not a pre-release" nightly clean
cp "$work/followed" "$STATE/releases"
name="clean: the newest one goes after a full release"
expect ok "deleted v0.2.0-nightly.20270112T0013" nightly clean
same "$(tags)" "$(sorted v0.1.0 v0.1.1-nightly.20270101-x v0.1.1-nightly.2027010 v0.2.0 v0.2.0-beta.1 v0.2.0-beta.2 v0.2.0-rc.20270101)"
name="clean: without a nightly version"
expect ok "" nightly clean
name="the images stay"
docker buildx imagetools inspect "$edge:0.1.1-nightly.20270110T2313" >/dev/null

echo "ok    $passed checks"
