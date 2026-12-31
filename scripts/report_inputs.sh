#!/usr/bin/env bash
# Collects in DIR what scripts/test_report.py needs besides the logs of the
# website's checks: the test results of the components from their releases, the
# scans of the images and crates of config/release.json for known
# vulnerabilities, and the open issues with the label `bug`.
#
#   scripts/report_inputs.sh DIR    (inside this repository)
#
# What a component or a scan does not give is left out: the report then rejects
# the release and says why.  Takes about four minutes, because crates.io allows
# one request a second.  Needs gh, Docker, jq and Python.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/components.sh

results=${1:?usage: scripts/report_inputs.sh DIR}
[[ $results != /* ]] || fail "DIR is inside this repository, so that a container can read it: $results"
owner=${SOURCES#https://github.com/}
mkdir -p "$results"/{components,scans,issues}

pinned() { jq --exit-status --raw-output ".components[\"$1\"].$2" "$MANIFEST"; }
# scan NAME VARIABLE=VALUE: keeps what the scan says, also when it finds something.
scan() {
  echo "== $1"
  env GITHUB_STEP_SUMMARY=/dev/null "$2" actions/known-vulnerabilities/known-vulnerabilities.sh 2>&1 | tee "$results/scans/$1.log" || true
}

for component in "${COMPONENTS[@]}"; do
  version=$(pinned "$component" version) image=$(pinned "$component" image)
  gh release download "v$version" --repo "$owner/$component" --pattern test-results.zip \
    --output "$results/components/$component.zip" --clobber ||
    echo "$component $version gives no test-results.zip" >&2
  scan "image-$component" "IMAGE=$image"
done
docker build --quiet --file deploy/edge/Dockerfile --tag gomoku-edge:report . >/dev/null
scan image-gomoku-edge IMAGE=gomoku-edge:report
# The program in the image does not name its crates, the lock file does.
revision=$(pinned gomoku-rs revision)
curl --silent --show-error --fail --location --retry 3 --output "$results/Cargo.lock" \
  "https://raw.githubusercontent.com/$owner/gomoku-rs/$revision/Cargo.lock"
scan crates-gomoku-rs "LOCKFILES=$results/Cargo.lock"

for repository in "${COMPONENTS[@]}" gomoku-deploy; do
  gh api "repos/$owner/$repository/issues?labels=bug&state=open&per_page=100" >"$results/issues/$repository.json"
done
