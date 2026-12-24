#!/usr/bin/env bash
# The rules of a release of one component; see action.yml.
#
#   component-release.sh check      pull request PULL_REQUEST
#   component-release.sh publish    the checked out commit
#
# Works in the component's checkout: HEAD is the commit in question, HEAD^1
# the state before it.  Needs gh, jq, the variables that GitHub sets, and for
# `publish` DEFAULT_BRANCH.  With IMAGE, a release also names the image of its
# commit after the version (../component-image).  FILES, one per line, are
# attached to a release.  With DEVELOPMENT=true an ordinary change may set the
# next version as X.Y.Z-dev.
#
# DRY_RUN=1 makes `publish` say what it would create, without creating it.
set -euo pipefail

VERSION='[0-9]+\.[0-9]+\.[0-9]+(-(beta|rc)\.[0-9]+)?'
CHANGELOG=CHANGELOG.md

fail() {
  echo "FAILED: $1" >&2
  exit 1
}

# The version in the title of a release, "" if it is the title of anything
# else.  A title that begins like a release has to be one.
released_by() {
  if [[ $1 =~ ^chore\(release\):\ v($VERSION)(\ \(#[0-9]+\))?$ ]]; then
    echo "${BASH_REMATCH[1]}"
  elif [[ $1 == "chore(release)"* ]]; then
    fail "the title '$1' is not 'chore(release): vX.Y.Z' (or vX.Y.Z-beta.N, vX.Y.Z-rc.N)"
  fi
}

# The text of a version in the changelog of a commit, without its heading.
section() {
  local commit=$1 version=$2
  git cat-file -e "$commit:$CHANGELOG" 2>/dev/null || return 0
  git show "$commit:$CHANGELOG" | awk -v version="$version" '
    /^## / { inside = ($2 == version && $3 == "-" && $4 ~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/ && NF == 4); next }
    inside { print }' | sed -e '/./,$!d'
}

# What the sources and the changelog of HEAD have to say for this release.
check_release() {
  local version=$1 actual
  actual=$(scripts/version.sh)
  [ "$actual" = "$version" ] || fail "the title releases $version, but the sources say $actual"
  [ -n "$(section HEAD "$version")" ] ||
    fail "$CHANGELOG has no text under '## $version - YYYY-MM-DD'"
  [ -z "$(section 'HEAD^1' "$version")" ] ||
    fail "$CHANGELOG already had a section for $version before this change"
}

# Fails unless the release of a version has FILES, as they are here.
check_files() {
  local version=$1 file attached
  attached=$(mktemp)
  for file in "${files[@]}"; do
    gh release download "v$version" --repo "$GITHUB_REPOSITORY" --pattern "$(basename "$file")" --output - >"$attached" ||
      fail "v$version is published, but $file cannot be downloaded from it to compare: run this again, or see whether it is attached"
    cmp --silent "$attached" "$file" || fail "$file attached to v$version is not the one of this commit"
  done
  rm "$attached"
}

# Versions in a form that `sort --version-sort` puts in order: -dev, -beta.N,
# -rc.N, release.  `~` sorts before the end of the text.
sortable() { sed -e 's/-dev$/~~dev/' -e 's/-/~/' <<<"$1"; }

# Whether an ordinary change with this title may go from one version to the
# other: to the next one with -dev, which after a pre-release may be the same
# X.Y.Z, or by a revert from a -dev version back to a published one
# or to a lower -dev.
development() {
  local before=$1 after=$2 title=$3 highest
  [ "${DEVELOPMENT:-}" = true ] || return 1
  if [[ $before == *-dev && $title == 'fix: revert "'* ]] &&
    { [[ $after == *-dev ]] || [ -n "$(tagged "$after")" ]; }; then
    highest=$(printf '%s\n' "${before%-dev}" "${after%%-*}" | sort --version-sort | tail -n 1)
    [ "$highest" != "${before%-dev}" ] || return 0
  fi
  [[ $after =~ ^[0-9]+\.[0-9]+\.[0-9]+-dev$ ]] || return 1
  [ "${after%-dev}" != "$before" ] || return 1
  highest=$(printf '%s\n' "${before%%-*}" "${after%-dev}" | sort --version-sort | tail -n 1)
  [ "$highest" = "${after%-dev}" ]
}

# The commit that the tag of a version names, "" if there is no such tag.
tagged() {
  gh api "repos/$GITHUB_REPOSITORY/git/matching-refs/tags/v$1" |
    jq --raw-output --arg ref "refs/tags/v$1" '.[] | select(.ref == $ref) | .object.sha'
}

check() {
  local title version tag before after lower tree allowed
  # Asked now: a job that is run again keeps the title of its first run.
  title=$(gh api "repos/$GITHUB_REPOSITORY/pulls/$PULL_REQUEST" | jq --raw-output .title)
  version=$(released_by "$title")
  after=$(scripts/version.sh)

  if [ -n "$version" ]; then
    check_release "$version"
    tag=$(tagged "$version")
    [ -z "$tag" ] || fail "v$version is already published"
    echo "ok    releases $version"
    return
  fi

  if ! git cat-file -e 'HEAD^1:scripts/version.sh' 2>/dev/null; then
    echo "ok    the target branch has no scripts/version.sh to compare with"
    return
  fi
  tree=$(mktemp -d)
  git worktree add --quiet --detach "$tree" 'HEAD^1'
  before=$(cd "$tree" && scripts/version.sh)
  git worktree remove --force "$tree"
  if [ "$before" = "$after" ]; then
    echo "ok    the version stays $after"
  elif [[ $title == 'fix: revert "chore(release): v'"$before"'"'* || $title == 'fix: revert "chore(release): v'"$before"' (#'* ]]; then
    tag=$(tagged "$before")
    [ -z "$tag" ] || fail "v$before is published and cannot be reverted: release a newer version"
    lower=$(printf '%s\n' "$(sortable "$before")" "$(sortable "$after")" | sort --version-sort | head -n 1)
    [ "$lower" = "$(sortable "$after")" ] ||
      fail "a revert of $before cannot go up to $after"
    echo "ok    the revert of $before goes back to $after"
  elif development "$before" "$after" "$title"; then
    echo "ok    the version goes from $before to $after"
  else
    allowed="only a pull request 'chore(release): v$after' may change the version"
    [[ ${DEVELOPMENT:-} != true ]] || allowed="only a release may change the version, or a change to the next X.Y.Z-dev, or the revert of that change"
    fail "$allowed ($before to $after)"
  fi
}

publish() {
  local title version commit tag release draft id file image='' options=() files=()
  # A branch can have a commit with the title of a release before it is merged.
  [[ ${GITHUB_EVENT_NAME:-} == push && -n ${DEFAULT_BRANCH:-} && ${GITHUB_REF:-} == "refs/heads/$DEFAULT_BRANCH" ]] ||
    fail "publishes only for a push to the default branch, not for ${GITHUB_EVENT_NAME:-} on ${GITHUB_REF:-}"
  title=$(git log -1 --format=%s HEAD)
  version=$(released_by "$title")
  if [ -z "$version" ]; then
    echo "skip  '$title' is not a release"
    return
  fi
  check_release "$version"
  mapfile -t files < <(grep . <<<"${FILES:-}" || true)
  for file in "${files[@]}"; do
    [ -f "$file" ] || fail "there is no file $file to attach"
  done

  commit=$(git rev-parse HEAD)
  tag=$(tagged "$version")
  [ -z "$tag" ] || [ "$tag" = "$commit" ] || fail "v$version already names $tag, not $commit"
  # With this token the list also has drafts.
  release=$(gh api --paginate "repos/$GITHUB_REPOSITORY/releases?per_page=100" |
    jq --compact-output --arg tag "v$version" '.[] | select(.tag_name == $tag)')
  # With files a release is a draft until all of them are there.  A run that
  # was stopped in between leaves its draft; this one begins again.
  draft=$(jq --raw-output --arg commit "$commit" \
    'select(.draft and .target_commitish == $commit and .author.login == "github-actions[bot]") | .id' <<<"$release")
  if [[ ${#files[@]} -gt 0 && $draft =~ ^[0-9]+$ ]]; then
    id=$draft release=''
  else
    id='' release=$(jq --raw-output .html_url <<<"$release")
  fi
  if [ -n "$release" ]; then
    [ -n "$tag" ] || fail "there is a release for v$version without a tag. If it is a draft left by an earlier run, delete it by hand and run this again: $release"
    check_files "$version"
    echo "ok    v$version is already published: $release"
    return
  fi

  [[ $version != *-* ]] || options=(--prerelease)
  if [ -n "${DRY_RUN:-}" ]; then
    echo "dry   would publish v$version at $commit ${options[*]}"
    return
  fi
  # First the image, so that a published release always has one.
  if [ -n "${IMAGE:-}" ]; then
    image=$("$(dirname "$0")/../component-image/component-image.sh" version "$version")
    image=$'\n'"Image: \`$IMAGE:$version\`, digest \`$image\`"
  fi
  [ -z "$id" ] || gh api --method DELETE "repos/$GITHUB_REPOSITORY/releases/$id"
  { section HEAD "$version" && echo "$image"; } |
    gh release create "v$version" "${files[@]}" --repo "$GITHUB_REPOSITORY" --target "$commit" \
      --title "v$version" --notes-file - "${options[@]}"
  tag=$(tagged "$version")
  [ "$tag" = "$commit" ] || fail "v$version names '$tag' after publishing, not $commit"
  check_files "$version"
  echo "ok    v$version is published at $commit"
}

case ${1:-} in
  check | publish)
    git rev-parse --verify --quiet 'HEAD^1^{commit}' >/dev/null ||
      fail "the checkout has no parent commit to compare with: use 'fetch-depth: 2'"
    "$1"
    ;;
  *) fail "usage: component-release.sh check|publish" ;;
esac
