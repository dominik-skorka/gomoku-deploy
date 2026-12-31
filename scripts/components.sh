# shellcheck shell=bash
# What pin.sh, check_release.sh and nightly.sh know about the components.  To
# be sourced from the root of this repository, after `set -euo pipefail`.
# shellcheck disable=SC2034  # used by the scripts that source this file

MANIFEST=config/release.json
CHANGES=config/changelog.json
COMPONENTS=(gomoku gomoku-rs gomoku-web)
# Image and prefix of the variables of a component.
declare -A IMAGE=([gomoku]=gomoku-api [gomoku-rs]=gomoku-api-rust [gomoku-web]=gomoku-web)
declare -A PREFIX=([gomoku]=GOMOKU [gomoku-rs]=GOMOKU_RS [gomoku-web]=GOMOKU_WEB)
# The tests put their own here.
SOURCES=${GOMOKU_TEST_SOURCES:-https://github.com/dominik-skorka}
REGISTRY=${GOMOKU_TEST_REGISTRY:-ghcr.io/dominik-skorka}

FULL='[0-9]+\.[0-9]+\.[0-9]+'
RELEASED="$FULL(-(beta|rc)\.[0-9]+)?"
# Of the website only (nightly.sh).
NIGHTLY="$FULL-nightly\.[0-9]{8}(T[0-9]{4})?" # the first ones had no time
SNAPSHOT="$FULL-snapshot\.[0-9]{8}T[0-9]{4}"
FOR_TESTS="$NIGHTLY|$SNAPSHOT"

fail() {
  echo "FAILED: $1" >&2
  exit 1
}

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# Fetches the history of a component, without its files, to $work/COMPONENT.
fetch_history() {
  git clone --quiet --bare --filter=tree:0 "$SOURCES/$1.git" "$work/$1" || fail "$1 cannot be fetched"
}
history() { git --git-dir="$work/$1" "${@:2}"; }

# The highest of the versions on the input; a pre-release is before its version.
highest() { sed 's/-/~/' | sort --version-sort | tail -n 1 | sed 's/~/-/'; }

# "VERSION COMMITS": the release of this commit and 0, otherwise the last full
# release before it and the number of commits since then (0.0.0 without one).
version_of() {
  local component=$1 commit=$2 version
  version=$(history "$component" tag --points-at "$commit" | sed -nE "s/^v($RELEASED)\$/\1/p" | highest)
  if [ -n "$version" ]; then
    echo "$version 0"
    return
  fi
  version=$(history "$component" tag --merged "$commit" | sed -nE "s/^v($FULL)\$/\1/p" | highest)
  if [ -n "$version" ]; then
    echo "$version $(history "$component" rev-list --count "v$version..$commit")"
  else
    echo "0.0.0 $(history "$component" rev-list --count "$commit")"
  fi
}

# Fails unless the commit is on the default branch.
on_default_branch() {
  history "$1" merge-base --is-ancestor "$2" HEAD 2>/dev/null ||
    fail "$1: $2 is not on the default branch"
}
