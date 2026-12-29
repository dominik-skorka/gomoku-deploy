#!/usr/bin/env bash
# The image of each commit of a component; see action.yml.
#
#   component-image.sh save             writes the image LOCAL to DIRECTORY
#   component-image.sh publish          pushes it from there as IMAGE:sha-<commit>
#   component-image.sh version X.Y.Z    names the image of this commit IMAGE:X.Y.Z
#                                       and prints its digest
#
# The commit is that of the push.  A scheduled or manual run on the default
# branch may name another one as COMMIT (a nightly version of the website).
#
# An image that is in the registry is never replaced, and an answer of the
# registry that is not clear stops the script.  Needs docker, curl, jq,
# GH_TOKEN and the variables that GitHub sets.  A registry on localhost is for
# the tests: it is asked without encryption and without a login.
set -euo pipefail

fail() {
  echo "FAILED: $1" >&2
  exit 1
}

commit=${COMMIT:-${GITHUB_SHA:-}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# Every kind of manifest, so that the registry sends the one it has.
KINDS=(
  application/vnd.oci.image.index.v1+json
  application/vnd.docker.distribution.manifest.list.v2+json
  application/vnd.oci.image.manifest.v1+json
  application/vnd.docker.distribution.manifest.v2+json
)

# Prepares requests for the manifests of IMAGE.
connect() {
  local host=${IMAGE%%/*} name=${IMAGE#*/} token scheme=https
  : >"$work/authorization"
  if [[ $host == localhost:* ]]; then
    scheme=http
  else
    # In files and pipes, because the arguments of a command are visible.
    token=$(printf 'user = "%s:%s"\n' "$GITHUB_ACTOR" "$GH_TOKEN" |
      curl --config - --silent --show-error --fail --max-time 30 \
        "https://$host/token?service=$host&scope=repository:$name:pull,push" |
      jq --raw-output --exit-status .token) || fail "$host gives no access to $name"
    printf 'header = "Authorization: Bearer %s"\n' "$token" >"$work/authorization"
  fi
  manifests=$scheme://$host/v2/$name/manifests
}

request() { curl --config "$work/authorization" --silent --show-error --max-time 60 "$@"; }

# The digest of a tag, "" if there is no such tag.  Leaves the manifest in
# $work/manifest and its kind in $work/kind.
digest() {
  local status accept=() kind
  for kind in "${KINDS[@]}"; do accept+=(--header "Accept: $kind"); done
  status=$(request "${accept[@]}" --output "$work/manifest" --write-out '%{http_code}\n%{content_type}' "$manifests/$1") ||
    fail "the registry does not answer for $IMAGE:$1"
  echo "${status#*$'\n'}" >"$work/kind"
  case ${status%%$'\n'*} in
    200) echo "sha256:$(sha256sum <"$work/manifest" | cut -d ' ' -f 1)" ;;
    404) ;;
    *) fail "the registry answers ${status%%$'\n'*} for $IMAGE:$1: $(head -c 500 "$work/manifest")" ;;
  esac
}

# Fails unless this is a push to the default branch, or a run on it that names
# its commit: nothing else publishes.
only_default_branch() {
  local event=${GITHUB_EVENT_NAME:-} default=${DEFAULT_BRANCH:-}
  # A schedule runs on no other branch, and its event does not name it.
  [[ $event != schedule || -n $default ]] || default=${GITHUB_REF#refs/heads/}
  if [[ -n $default && ${GITHUB_REF:-} == "refs/heads/$default" ]]; then
    case $event in
      push) [ -n "${COMMIT:-}" ] || return 0 ;;
      schedule | workflow_dispatch) [[ ! ${COMMIT:-} =~ ^[0-9a-f]{40}$ ]] || return 0 ;;
    esac
  fi
  fail "only for a push to the default branch, not for $event on ${GITHUB_REF:-}"
}

# Fails unless a local image says that it was built from this commit.
of_this_commit() {
  local revision
  revision=$(docker image inspect --format '{{index .Config.Labels "org.opencontainers.image.revision"}}' "$1")
  [ "$revision" = "$commit" ] || fail "the image $1 is of the commit '$revision', not $commit"
}

save() {
  of_this_commit "$LOCAL"
  mkdir -p "$DIRECTORY"
  docker image inspect --format '{{.Id}}' "$LOCAL" >"$DIRECTORY/id"
  # Under the name it is published by, so that `publish` needs no other.
  docker tag "$LOCAL" "$IMAGE:sha-$commit"
  docker save "$IMAGE:sha-$commit" | gzip -1 >"$DIRECTORY/image.tar.gz"
  echo "ok    saved $(cat "$DIRECTORY/id"), $(du -h "$DIRECTORY/image.tar.gz" | cut -f 1)"
}

publish() {
  local tag=sha-$commit found id
  connect
  found=$(digest "$tag")
  if [ -n "$found" ]; then
    echo "ok    $IMAGE:$tag is already published: $found"
    return
  fi
  [ -s "$DIRECTORY/image.tar.gz" ] ||
    fail "the saved image is gone (it is kept for one day): run all jobs of this commit again"
  docker load --quiet --input "$DIRECTORY/image.tar.gz"
  id=$(docker image inspect --format '{{.Id}}' "$IMAGE:$tag") || fail "the saved file has no image of $commit"
  [ "$id" = "$(cat "$DIRECTORY/id")" ] || fail "the loaded image is $id, the checked one was $(cat "$DIRECTORY/id")"
  of_this_commit "$IMAGE:$tag"
  [[ $IMAGE == localhost:* ]] ||
    docker login "${IMAGE%%/*}" --username "$GITHUB_ACTOR" --password-stdin <<<"$GH_TOKEN"
  docker push --quiet "$IMAGE:$tag"
  connect # again: the push may outlive the access
  found=$(digest "$tag")
  [ -n "$found" ] || fail "$IMAGE:$tag is not there after pushing"
  echo "ok    $IMAGE:$tag is published: $found, image $id"
}

version() {
  local wanted found status
  connect
  found=$(digest "$1")
  wanted=$(digest "sha-$commit")
  [ -n "$wanted" ] || fail "there is no image $IMAGE:sha-$commit"
  if [ -z "$found" ]; then
    # The same bytes under another name keep their digest.
    status=$(request --request PUT --header "Content-Type: $(cat "$work/kind")" --data-binary "@$work/manifest" \
      --output "$work/answer" --write-out '%{http_code}' "$manifests/$1") ||
      fail "the registry does not answer for $IMAGE:$1"
    [ "$status" = 201 ] || fail "the registry answers $status for the new $IMAGE:$1: $(head -c 500 "$work/answer")"
    found=$(digest "$1")
  fi
  [ "$found" = "$wanted" ] || fail "$IMAGE:$1 is '$found', but the image of this commit is $wanted. The number is taken: release a newer version"
  echo "$found"
}

case ${1:-} in
  save | publish)
    only_default_branch
    "$1"
    ;;
  version)
    only_default_branch
    version "${2:?usage: component-image.sh version X.Y.Z}"
    ;;
  *) fail "usage: component-image.sh save|publish|version X.Y.Z" ;;
esac
