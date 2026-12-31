#!/usr/bin/env bash
# Checks config/release.json, the manifest of the website, and
# config/changelog.json, the changes of each version that the page shows, and
# the difficulty levels in config/levels-v1.json:
#
# - compose.yaml and compose.build.yaml name the same images and commits;
# - each commit is on the default branch of its component, and its version is
#   right;
# - each image exists and was built from its commit;
# - a full version X.Y.Z has released components only;
# - every image has a digest, and Caddy the same one everywhere;
# - what a published version runs is not changed under the same number;
# - the changes are there in English and Polish, newest version first, and a
#   release has its own (that of a nightly or snapshot version is in English only);
# - each level has an id of its own, the default level is one of them, and
#   config/config.json has no levels.
#
#   scripts/check_release.sh
#
# Needs git, jq and docker (to ask the registry).
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/components.sh

version=$(jq --raw-output .version "$MANIFEST")
date=$(jq --raw-output '.date // ""' "$MANIFEST")
if [[ $version =~ ^$FULL-dev$ ]]; then
  [ -z "$date" ] || fail "$version is not a release and has no date"
elif [[ $version =~ ^$RELEASED$ ]]; then
  [[ $date =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || fail "the release $version needs its date (YYYY-MM-DD), not '$date'"
elif [[ $version =~ ^($FOR_TESTS)$ ]]; then
  day=${version##*.}
  [ "${date//-/}" = "${day%T*}" ] || fail "the version $version is not of '$date'"
else
  fail "'$version' is not X.Y.Z, X.Y.Z-beta.N, X.Y.Z-rc.N, X.Y.Z-nightly.YYYYMMDDTHHMM, X.Y.Z-snapshot.YYYYMMDDTHHMM or X.Y.Z-dev"
fi
[ "$(jq --compact-output '.components | keys' "$MANIFEST")" = '["gomoku-rs","gomoku-web"]' ] ||
  fail "$MANIFEST does not have exactly the components ${COMPONENTS[*]}"

moving=$(sed -nE 's/^ +image: //p' compose.yaml compose.https.yaml | grep --invert-match --extended-regexp '@sha256:[0-9a-f]{64}$' || true)
[ -z "$moving" ] || fail "compose.yaml or compose.https.yaml names '$moving' without a digest"
caddy=$(sed -nE 's/^( +image:|FROM) (caddy:.*)$/\2/p' compose.yaml compose.https.yaml deploy/edge/Dockerfile)
[ "$(uniq <<<"$caddy" | wc -l)" = 1 ] && [ "$(wc -l <<<"$caddy")" = 3 ] ||
  fail "compose.yaml, compose.https.yaml and deploy/edge/Dockerfile do not name the same Caddy: $caddy"

# Whether this repository has the tag; `git ls-remote` answers 2 when not.
published() {
  local status=0
  git ls-remote --quiet --exit-code origin "refs/tags/v$1" >/dev/null || status=$?
  case $status in
    0) return 0 ;;
    2) return 1 ;;
    *) fail "the tags of this repository cannot be read" ;;
  esac
}
frozen=
if published "$version"; then
  git fetch --quiet --no-tags origin "refs/tags/v$version"
  git diff --quiet FETCH_HEAD -- 'compose*.yaml' config deploy ||
    fail "v$version is published, and this is something else: set the next version with -dev in $MANIFEST"
  frozen=yes
elif [[ $version == *-* ]] && published "${version%%-*}"; then
  fail "v${version%%-*} is published: $version has to be the next version"
fi

for component in "${COMPONENTS[@]}"; do
  prefix=${PREFIX[$component]} name=$REGISTRY/${IMAGE[$component]}
  IFS=$'\t' read -r said after revision image < <(jq --raw-output --arg component "$component" \
    '.components[$component] | [.version, .commits_after, .revision, .image] | @tsv' "$MANIFEST")
  jq --exit-status --arg component "$component" '.components[$component].commits_after | type == "number"' "$MANIFEST" >/dev/null ||
    fail "$component: commits_after is not a number"
  [[ $revision =~ ^[0-9a-f]{40}$ ]] || fail "$component: '$revision' is not a commit"
  [[ $image =~ ^"$name"@sha256:[0-9a-f]{64}$ ]] || fail "$component: '$image' is not $name with a digest"

  # The files as they are, without the variables that may be set here.
  started=$(sed -nE "s|^ +image: (${name}[@:].*)\$|\1|p" compose.yaml)
  [ "$started" = "$image" ] || fail "$component: compose.yaml starts '$started', the manifest says '$image'"
  built=$(sed -nE "s|^ +context: \\\$\{${prefix}_CONTEXT:-$SOURCES/$component\.git#([0-9a-f]+)\}\$|\1|p" compose.build.yaml)
  told=$(sed -nE "s|^ +REVISION: \\\$\{${prefix}_REVISION:-\\\$\{${prefix}_CONTEXT:-([0-9a-f]+)\}\}\$|\1|p" compose.build.yaml)
  [ "$built" = "$revision" ] || fail "$component: compose.build.yaml builds '$built', the manifest says $revision"
  [ "$told" = "$revision" ] || fail "$component: compose.build.yaml names the commit '$told', the manifest says $revision"

  fetch_history "$component"
  on_default_branch "$component" "$revision"
  actual=$(version_of "$component" "$revision")
  # A commit may get a tag after it was published here as a development one.
  [ "$said $after" = "$actual" ] || [ -n "$frozen" ] ||
    fail "$component: $revision is '$actual' (version, commits after it), the manifest says '$said $after'. Run scripts/pin.sh again"
  if [[ $version =~ ^$FULL$ ]]; then
    [[ $after = 0 && $said =~ ^$FULL$ ]] ||
      fail "the full version $version needs a full release of $component, not $said and $after commits"
  fi

  docker buildx imagetools inspect --format '{{json .Image}}' "$image" >"$work/image" ||
    fail "$component: the registry does not give the image $image"
  # One image, or one per platform.
  label=$(jq --raw-output '[.. | objects | .Labels? // empty | .["org.opencontainers.image.revision"]] | unique | join(" ")' "$work/image")
  [ "$label" = "$revision" ] || fail "$component: the image is of the commit '$label', the manifest says $revision"
  echo "ok    $component: $said, $after commits after it, at $revision"
done

# The page shows the file as it is and hides all of it if one entry is wrong.
# jq takes an empty file without a word.
[ "$(jq --slurp length "$CHANGES")" = 1 ] || fail "$CHANGES cannot be read as one JSON document"
# A nightly or snapshot version has its own entry first, made by nightly.sh: English only.
if [[ $version =~ ^($FOR_TESTS)$ ]]; then
  jq --exit-status --arg version "$version" --arg date "$date" '.versions[0] |
    .version == $version and .date == $date and (.changes | keys) == ["en"] and
    (.changes.en | type == "array" and length > 0 and all(.[]; type == "string" and test("\\S")))' "$CHANGES" >/dev/null 2>&1 ||
    fail "$CHANGES needs the changes of $version, $date, in English, as its first entry"
  jq 'del(.versions[0])' "$CHANGES" >"$work/written"
else
  cat "$CHANGES" >"$work/written"
fi
problem=$(jq --raw-output --arg version "^$RELEASED\$" '
  def texts: type == "array" and length > 0 and all(.[]; type == "string" and test("\\S"));
  if (type != "object") or (.versions | type != "array") then "there is no list of versions"
  else first(.versions[] |
    if type != "object" or (.version | type != "string") or (.version | test($version) | not) then "\(.) has no version X.Y.Z, X.Y.Z-beta.N or X.Y.Z-rc.N"
    elif (.date | type != "string") or (.date | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$") | not) then "\(.version) needs its date (YYYY-MM-DD)"
    elif (.changes | type != "object") or (.changes | keys != ["en", "pl"]) or (.changes | all(.[]; texts) | not) then "\(.version) needs its changes in English and Polish"
    elif (.changes.en | length) != (.changes.pl | length) then "\(.version) has not the same number of changes in English and Polish"
    else empty end) // ""
  end' "$work/written") || fail "$CHANGES cannot be read"
[ -z "$problem" ] || fail "$CHANGES: $problem"
listed=$(jq --raw-output '.versions[].version' "$work/written")
# A pre-release is before its version, as in `highest`.
[ "$listed" = "$(tr - '~' <<<"$listed" | sort --version-sort --reverse --unique | tr '~' -)" ] ||
  fail "$CHANGES does not have each version once, newest first"
[[ $(tail -n +2 <<<"$listed") != *-* ]] ||
  fail "$CHANGES: a pre-release is only the first entry; a newer version replaces it"
newest=$(jq --raw-output '.versions[0] // {} | "\(.version // "") \(.date // "")"' "$work/written")
if [[ $version == *-dev || $version =~ ^($FOR_TESTS)$ ]]; then
  [ "$newest" = " " ] || [ "$(printf '%s\n' "${newest% *}" "${version%%-*}" | highest)" != "${newest% *}" ] ||
    fail "$CHANGES has changes of ${newest% *}, which is not released yet"
else
  [ "$newest" = "$version $date" ] || fail "$CHANGES needs the changes of $version, $date, as its first entry, not '$newest'"
fi
echo "ok    $CHANGES has the changes of each version"

levels=config/levels-v1.json
problem=$(jq --slurp --raw-output '
  if length != 1 then "it is not one JSON document"
  else .[0] | [.levels[].id] as $ids
    | if ($ids | unique | length) != ($ids | length) then "an id is used twice"
      elif .defaultLevel | IN($ids[]) | not then "the default level \(.defaultLevel) is not one of the levels"
      else "" end
  end' "$levels") || fail "$levels cannot be read"
[ -z "$problem" ] || fail "$levels: $problem"
jq --exit-status 'has("levels") or has("defaultLevel") | not' config/config.json >/dev/null ||
  fail "config/config.json has levels: they belong in $levels"
echo "ok    $levels has the levels"

echo "ok    the website is $version"
