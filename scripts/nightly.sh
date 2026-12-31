#!/usr/bin/env bash
# A nightly version of the website, X.Y.Z-nightly.YYYYMMDDTHHMM: the newest checked
# commit of each component on the newest `main`, published for tests without a
# release pull request (docs/adr/0005-nightly-versions.md).  With KIND=snapshot,
# a snapshot version, X.Y.Z-snapshot.YYYYMMDDTHHMM: the same on demand, for no
# evening (docs/adr/0006-snapshot-versions.md).  Used only by nightly.yml and
# snapshot.yml in .github/workflows, in this order:
#
#   scripts/nightly.sh due             says for which evening one is wanted; a
#                                      snapshot always is
#   scripts/nightly.sh compose         commits it to a branch KIND/... and
#                                      pushes that; no nightly version if
#                                      nothing changed
#   scripts/nightly.sh publish         publishes the checked out commit
#   scripts/nightly.sh clean           deletes that branch, and old versions of
#                                      both kinds
#
# The time in the number is that of `compose`, in Warsaw.  `due` and `compose`
# write what they found to GITHUB_OUTPUT.
# With REHEARSAL=true, `due` always wants one and `clean` deletes only the
# branch.  Needs git, jq, docker (to ask the registry), gh with GH_TOKEN, a
# checkout with all commits and tags, and the variables that GitHub sets.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/components.sh

ZONE=Europe/Warsaw
FROM=22 UNTIL=12 # hours of the evening and of the day after it
ATTEMPTS=2       # failed runs, after which the evening has no version
KEEP=7           # days
AGAIN=5          # more questions for an image that the registry should have
PAUSE=${GOMOKU_TEST_PAUSE:-12} # seconds before each of them
KIND=${KIND:-nightly}
case $KIND in
  nightly) VERSION=$NIGHTLY ;;
  snapshot) VERSION=$SNAPSHOT ;;
  *) fail "KIND is nightly or snapshot, not '$KIND'" ;;
esac
IMAGE_OF_EDGE=$REGISTRY/gomoku-edge
WORKFLOW=nightly.yml
WEB=https://github.com/${GITHUB_REPOSITORY%/*}
now=${GOMOKU_TEST_NOW:-$(date +%s)}

output() { echo "$1" >>"${GITHUB_OUTPUT:-/dev/stdout}"; }
# The beginning of the evening in UTC.  The day with dashes: Ubuntu 26.04 has a
# `date` that takes no other after TZ.
evening() { date --utc --date="TZ=\"$ZONE\" ${1:0:4}-${1:4:2}-${1:6:2} $FROM:00" +%Y-%m-%dT%H:%M:%SZ; }
# Writes the version tags of this repository to $work/versions, the newest
# first.  A nightly version knows nothing of snapshots, so that one of the
# afternoon does not make the evening look as if nothing had changed.
versions() {
  local known="$RELEASED|$NIGHTLY"
  [ "$KIND" = nightly ] || known+="|$SNAPSHOT"
  git for-each-ref --sort=-creatordate --format='%(refname:strip=2)' refs/tags |
    sed -nE "/^v($known)\$/p" >"$work/versions"
}
# Every release of this repository as one JSON list; with this token also drafts.
releases() { gh api --paginate "repos/$GITHUB_REPOSITORY/releases?per_page=100" | jq --slurp 'add // []'; }
# The evening to which the number YYYYMMDDTHHMM belongs: until 22:00 the one
# before, since a version may be composed after midnight.
evening_of() {
  if [[ $1 == *T* ]] && [ "${1#*T}" -lt "${FROM}00" ]; then
    date --utc --date="${1%T*} -1 day" +%Y%m%d
  else
    echo "${1%T*}"
  fi
}
# The tag of the version of an evening, "" without one.
published_on() {
  local tag
  git ls-remote --tags origin 'refs/tags/v*-nightly.*' >"$work/tags" || fail "the tags of this repository cannot be read"
  sed -nE "s|^[0-9a-f]+\trefs/tags/(v$NIGHTLY)\$|\1|p" "$work/tags" >"$work/nightly"
  while read -r tag; do
    [ "$(evening_of "${tag##*.}")" != "$1" ] || { echo "$tag" && return; }
  done <"$work/nightly"
}
only_default_branch() {
  [[ (${GITHUB_EVENT_NAME:-} == schedule || ${GITHUB_EVENT_NAME:-} == workflow_dispatch) &&
    -n ${DEFAULT_BRANCH:-} && ${GITHUB_REF:-} == "refs/heads/$DEFAULT_BRANCH" ]] ||
    fail "only for a scheduled or manual run on the default branch, not for ${GITHUB_EVENT_NAME:-} on ${GITHUB_REF:-}"
}

due() {
  local hour day published since failed manual=
  [ "${GITHUB_EVENT_NAME:-}" != workflow_dispatch ] || manual=yes
  if [ "${REHEARSAL:-}" = true ]; then
    day=$(TZ=$ZONE date --date="@$now" +%Y%m%d)
    echo "ok    a rehearsal"
    output "day=$day"
    return
  fi
  if [ "$KIND" = snapshot ]; then
    echo "ok    a snapshot, asked for by hand"
    output "day=$(TZ=$ZONE date --date="@$now" +%Y%m%d)"
    return
  fi
  hour=$((10#$(TZ=$ZONE date --date="@$now" +%H)))
  if [ "$hour" -ge "$FROM" ]; then
    day=$(TZ=$ZONE date --date="@$now" +%Y%m%d)
  elif [ "$hour" -lt "$UNTIL" ]; then
    # 13 hours back is the evening before, also when the clocks change.
    day=$(TZ=$ZONE date --date="@$((now - 13 * 3600))" +%Y%m%d)
  elif [ -n "$manual" ]; then
    day=$(evening_of "$(TZ=$ZONE date --date="@$now" +%Y%m%dT%H%M)")
  else
    echo "skip  it is $hour o'clock in $ZONE, before $FROM"
    return
  fi
  published=$(published_on "$day")
  if [ -n "$published" ]; then
    echo "skip  $day has its version"
    return
  fi
  if [ -n "$manual" ]; then
    echo "ok    $day needs its version, asked for by hand"
    output "day=$day"
    return
  fi
  since=$(evening "$day")
  failed=$(gh api "repos/$GITHUB_REPOSITORY/actions/workflows/$WORKFLOW/runs?event=schedule&status=failure&created=%3E%3D$since&per_page=1" |
    jq --exit-status .total_count) || fail "the earlier runs cannot be read"
  if [ "$failed" -ge "$ATTEMPTS" ]; then
    echo "skip  $day failed $failed times: no version this evening"
    return
  fi
  echo "ok    $day needs its version"
  output "day=$day"
}

# Whether the registry shows the image of a commit.
has_image() { # COMPONENT COMMIT
  docker buildx imagetools inspect --raw "$REGISTRY/${IMAGE[$1]}:sha-$2" >/dev/null 2>"$work/error" && return
  # Anything else says nothing about the image.
  grep --quiet --ignore-case 'not found' "$work/error" || fail "$1: the registry does not answer for $2: $(cat "$work/error")"
  return 1
}

# The newest commit of a component that has an image, not older than the one
# that `main` has.  Its CI publishes the image when all checks have passed.
# The registry sometimes says "not found" for an image that exists, so the
# check `publish-image` decides whether an older commit may be taken (#114).
# All its attempts count: a later one that failed does not take the image away.
newest() {
  local component=$1 pinned commit published again
  pinned=$(jq --raw-output --arg component "$component" '.components[$component].revision' "$MANIFEST")
  on_default_branch "$component" "$pinned"
  history "$component" rev-list --first-parent "$pinned..HEAD" >"$work/commits"
  while read -r commit; do
    if has_image "$component" "$commit"; then
      echo "$commit"
      return
    fi
    published=$(gh api "repos/${GITHUB_REPOSITORY%/*}/$component/commits/$commit/check-runs?check_name=publish-image&filter=all" |
      jq --exit-status --raw-output '.check_runs | map(.conclusion == "success") | if any then "yes" else "no" end') ||
      fail "$component: the checks of $commit cannot be read"
    if [ "$published" = no ]; then
      echo "      $component: $commit has no image, trying the one before" >&2
      continue
    fi
    for ((again = 0; again < AGAIN; again++)); do
      echo "      $component: the registry does not show the image of $commit yet, asking again" >&2
      sleep "$PAUSE"
      if has_image "$component" "$commit"; then
        echo "$commit"
        return
      fi
    done
    fail "$component: the registry does not show the image of $commit, which its CI has published"
  done <"$work/commits"
  echo "$pinned"
}

# What a version runs, without its number and date.
content() { git show "$1:$MANIFEST" | jq --sort-keys 'del(.version, .date)'; }

# The commit of a component in a version.
revision() { git show "$1:$MANIFEST" | jq --raw-output --exit-status --arg component "$2" '.components[$component].revision'; }
# The tag of the last full release; after `versions`.
full_release() {
  grep --max-count=1 --extended-regexp --line-regexp "v$FULL" "$work/versions" || fail "there is no full release"
}

# What the page says about full versions and pre-releases, without the entry of a nightly version.
written_changes() { git show "$1:$CHANGES" | jq --sort-keys '.versions |= map(select(.version | contains("-nightly.") | not))'; }

# Puts the entry of the version first in the changes that the page shows: the
# titles of the features and fixes in the components since the last full
# release.  They are in English only; the page shows them in every language.
add_changes() { # VERSION DATE
  local full component old new
  full=$(full_release)
  for component in "${COMPONENTS[@]}"; do
    old=$(revision "$full" "$component") new=$(jq --raw-output --arg component "$component" '.components[$component].revision' "$MANIFEST")
    history "$component" log --first-parent --format=%s "$old..$new" |
      LC_ALL=C.UTF-8 sed -nE -e 's/^(feat|fix)(\([^)]*\))?!?: *//' -e T -e 's/ *\(#[0-9]+\)$//' -e 's/^./\U&/p'
  done >"$work/titles"
  [ -s "$work/titles" ] || echo "Nothing new for players." >"$work/titles"
  jq --arg version "$1" --arg date "$2" --rawfile titles "$work/titles" \
    '.versions |= [{$version, $date, changes: {en: ($titles | split("\n") | map(select(. != "")))}}] + .' "$CHANGES" >"$work/changes"
  cat "$work/changes" >"$CHANGES"
}

compose() {
  local time current base version date component commit last branch
  time=$(TZ=$ZONE date --date="@$now" +%Y%m%dT%H%M)
  versions
  current=$(scripts/version.sh)
  base=${current%%-*}
  if [[ $current != *-dev ]]; then
    if ! grep --quiet --line-regexp --fixed-strings "v$current" "$work/versions"; then
      # Whoever asked for a snapshot must not take the green run for one.
      [ "$KIND" = nightly ] || fail "$current is being released: ask again after that"
      echo "skip  $current is being released"
      return
    fi
    # Nothing here has changed since that release; the components may have.
    [[ $current == *-* ]] || base=${base%.*}.$((${base##*.} + 1))
  fi
  version=$base-$KIND.$time

  for component in "${COMPONENTS[@]}"; do
    fetch_history "$component"
    commit=$(newest "$component")
    scripts/pin.sh "$component" "$commit"
  done
  date=${time:0:4}-${time:4:2}-${time:6:2}
  add_changes "$version" "$date"
  jq --arg version "$version" --arg date "$date" \
    '.version = $version | .date = $date' "$MANIFEST" >"$work/nightly" && cat "$work/nightly" >"$MANIFEST"

  export GIT_AUTHOR_DATE="@$now +0000" GIT_COMMITTER_DATE="@$now +0000"
  export GIT_AUTHOR_NAME='github-actions[bot]' GIT_COMMITTER_NAME='github-actions[bot]'
  export GIT_AUTHOR_EMAIL='41898282+github-actions[bot]@users.noreply.github.com'
  export GIT_COMMITTER_EMAIL=$GIT_AUTHOR_EMAIL
  git commit --quiet --message "chore($KIND): v$version" -- "$MANIFEST" "$CHANGES" compose.yaml compose.build.yaml

  last=$(head -n 1 "$work/versions")
  if [ "$KIND" = nightly ] && [ -n "$last" ] && [ "${REHEARSAL:-}" != true ] && [ "$(content "$last")" = "$(content HEAD)" ] &&
    git diff --quiet "$last" HEAD -- 'compose*.yaml' config deploy ":!$MANIFEST" ":!$CHANGES" &&
    [ "$(written_changes "$last")" = "$(written_changes HEAD)" ]; then
    echo "skip  nothing has changed since $last"
    return
  fi
  branch=$KIND/$time-${GITHUB_RUN_ID:?}
  git push --quiet origin "HEAD:refs/heads/$branch"
  echo "ok    v$version is on $branch"
  output "commit=$(git rev-parse HEAD)"
  output "version=$version"
}

# "- TEXT" for each commit of a range.  Numbers of pull requests get their
# repository, and nobody is mentioned.
commits() { # REPOSITORY GIT-COMMAND... RANGE
  "${@:2}" | sed -E -e "s|\(#([0-9]+)\)|(${GITHUB_REPOSITORY%/*}/$1#\1)|g" -e 's/@/@<!-- -->/g' -e 's/^/- /'
}

# The text of the release TAG of HEAD, whose file FILE starts it.
notes() { # TAG FILE
  local full before component old new changed='' how=automatically
  [ "$KIND" = nightly ] || how='on demand'
  versions
  full=$(full_release)
  before=$(head -n 1 "$work/versions")
  echo "The newest checked state of all components, made $how for tests. It is deleted after about $KEEP days."
  # shellcheck disable=SC2016
  printf '\nTo start it with Docker, at http://localhost:8080:\n\n```bash\ncurl -fLO %s\ndocker compose -f %s up -d\n```\n' \
    "$WEB/${GITHUB_REPOSITORY#*/}/releases/download/$1/$2" "$2"
  # The parent is the commit of `main`.
  for component in "${COMPONENTS[@]}"; do
    old=$(revision "$before" "$component") new=$(revision HEAD "$component")
    [ "$old" = "$new" ] || changed+=" [$component]($WEB/$component/compare/$old...$new)"
  done
  old=$(git rev-parse "$before^{commit}") new=$(git rev-parse 'HEAD^1')
  [[ ! $before =~ ^v($FOR_TESTS)$ ]] || old=$(git rev-parse "$before^1")
  [ "$old" = "$new" ] || changed+=" [${GITHUB_REPOSITORY#*/}]($WEB/${GITHUB_REPOSITORY#*/}/compare/$old...$new)"
  printf '\nChanged since %s:%s\n\n## Since %s\n' "$before" "${changed:- nothing}" "$full"
  for component in "${COMPONENTS[@]}"; do
    old=$(revision "$full" "$component") new=$(revision HEAD "$component")
    [ "$old" != "$new" ] || continue
    fetch_history "$component"
    printf '\n### %s\n\n' "$component"
    commits "$component" history "$component" log --first-parent --format=%s "$old..$new"
  done
  if [ "$(git rev-parse "$full^{commit}")" != "$(git rev-parse 'HEAD^1')" ]; then
    printf '\n### %s\n\n' "${GITHUB_REPOSITORY#*/}"
    commits "${GITHUB_REPOSITORY#*/}" git log --first-parent --format=%s "$full..HEAD^1"
  fi
}

# The commit of a tag in the published repository, "" without the tag.
tagged() {
  git ls-remote --tags origin "refs/tags/$1" >"$work/tagged" || fail "the tags of this repository cannot be read"
  cut -f 1 "$work/tagged"
}

publish() {
  local version tag commit found digest id file standalone
  only_default_branch
  version=$(scripts/version.sh)
  [[ $version =~ ^$VERSION$ ]] || fail "'$version' is not a $KIND version"
  git merge-base --is-ancestor 'HEAD^1' "refs/remotes/origin/$DEFAULT_BRANCH" || fail "the commit before HEAD is not on $DEFAULT_BRANCH"
  tag=v$version commit=$(git rev-parse HEAD)
  found=$(tagged "$tag")
  [ -z "$found" ] || fail "$tag is already published, at $found"
  if [ "$KIND" = nightly ]; then
    # Somebody may run a failed job again after a later run has published.
    found=$(published_on "$(evening_of "${version##*.}")")
    [ -z "$found" ] || fail "this evening has its version: $found"
  fi
  # GitHub refuses a release whose workflows are not those of the branch.
  git fetch --quiet origin "$DEFAULT_BRANCH"
  git diff --quiet HEAD FETCH_HEAD -- .github/workflows ||
    fail "the workflows on $DEFAULT_BRANCH have changed meanwhile: a new run composes the version again"
  digest=$(docker buildx imagetools inspect --format '{{.Manifest.Digest}}' "$IMAGE_OF_EDGE:sha-$commit") ||
    fail "there is no image of the edge for $commit"
  standalone=gomoku-$version.yaml
  scripts/standalone.sh "$IMAGE_OF_EDGE@$digest" >"$work/$standalone"
  notes "$tag" "$standalone" >"$work/notes"
  # A run that was stopped or failed leaves its draft, maybe that of another evening.
  # Those of the other kind may belong to a run that is still going.
  releases | jq --raw-output --arg version "^v$VERSION\$" '.[] | select(.draft and (.tag_name | test($version)) and .author.login == "github-actions[bot]") | .id' >"$work/drafts"
  while read -r id; do gh api --method DELETE "repos/$GITHUB_REPOSITORY/releases/$id"; done <"$work/drafts"
  # The image gets its number last, so that few numbers are used up without a
  # release; a published version always has its image.
  gh release create "$tag" "$MANIFEST" config/config.json config/levels-v1.json "$work/$standalone" --repo "$GITHUB_REPOSITORY" --target "$commit" \
    --title "$tag" --notes-file "$work/notes" --prerelease --draft
  found=$(env IMAGE="$IMAGE_OF_EDGE" COMMIT="$commit" actions/component-image/component-image.sh version "$version")
  [ "$found" = "$digest" ] || fail "the image of the edge got the number as $found, not as $digest"
  # shellcheck disable=SC2016
  printf '\nImage: `%s:%s`, digest `%s`\n' "$IMAGE_OF_EDGE" "$version" "$digest" >>"$work/notes"
  gh release edit "$tag" --repo "$GITHUB_REPOSITORY" --notes-file "$work/notes" --draft=false --prerelease --latest=false
  found=$(tagged "$tag")
  [ "$found" = "$commit" ] || fail "$tag names '$found' after publishing, not $commit"
  for file in "$MANIFEST" config/config.json config/levels-v1.json "$work/$standalone"; do
    gh release download "$tag" --repo "$GITHUB_REPOSITORY" --pattern "$(basename "$file")" --output - >"$work/attached" ||
      fail "$tag is published, but $file cannot be downloaded from it"
    cmp --silent "$work/attached" "$file" || fail "$(basename "$file") attached to $tag is not the one of this commit"
  done
  echo "ok    $tag is published at $commit"
}

clean() {
  local branch
  only_default_branch
  git ls-remote origin "refs/heads/$KIND/*" >"$work/branches" || fail "the branches cannot be read"
  sed -nE "s#^[0-9a-f]+\trefs/heads/($KIND/[0-9]{8}(T[0-9]{4})?-[0-9]+)\$#\1#p" "$work/branches" >"$work/temporary"
  while read -r branch; do
    git push --quiet origin ":refs/heads/$branch"
    echo "ok    deleted the branch $branch"
  done <"$work/temporary"
  [ "${REHEARSAL:-}" != true ] || return 0
  # Of both kinds: nothing starts by itself for the snapshots.
  delete_old "$NIGHTLY"
  delete_old "$SNAPSHOT"
}

# Deletes the old versions of one kind.
delete_old() { # PATTERN
  local day oldest newest tag id followed
  git ls-remote --tags origin 'refs/tags/v*' >"$work/tags" || fail "the tags of this repository cannot be read"
  sed -nE "s|^[0-9a-f]+\trefs/tags/(v$1)\$|\1|p" "$work/tags" >"$work/old"
  [ -s "$work/old" ] || return 0
  releases >"$work/releases"
  # The newest one stays for tests and to compare with, unless a full release
  # came after it.
  newest=$(LC_ALL=C sort --field-separator=. --key=4 "$work/old" | tail -n 1)
  followed=$(jq --raw-output --arg newest "$newest" --arg full "^v$FULL\$" '
    (map(select(.tag_name == $newest and (.draft | not))) | first | .published_at // "") as $time
    | any(.[]; (.tag_name | test($full)) and (.draft | not) and $time != "" and .published_at > $time)' "$work/releases")
  oldest=$(date --utc --date="$(TZ=$ZONE date --date="@$now" +%Y%m%d) -$KEEP days" +%Y%m%d)
  while read -r tag; do
    day=${tag##*.}
    [ "${day%T*}" -lt "$oldest" ] || continue
    if [ "$tag" = "$newest" ] && [ "$followed" != true ]; then
      echo "ok    $tag stays: there is no newer version"
      continue
    fi
    jq --exit-status --arg tag "$tag" 'all(.[] | select(.tag_name == $tag); .prerelease)' "$work/releases" >/dev/null ||
      fail "$tag is not a pre-release: look at it by hand"
    # The tag of a release cannot be deleted before the release.
    jq --raw-output --arg tag "$tag" '.[] | select(.tag_name == $tag) | .id' "$work/releases" >"$work/ids"
    while read -r id; do gh api --method DELETE "repos/$GITHUB_REPOSITORY/releases/$id"; done <"$work/ids"
    git push --quiet origin ":refs/tags/$tag"
    echo "ok    deleted $tag"
  done <"$work/old"
}

case ${1:-} in
  due | compose | publish | clean) "$1" ;;
  *) fail "usage: nightly.sh due|compose|publish|clean" ;;
esac
