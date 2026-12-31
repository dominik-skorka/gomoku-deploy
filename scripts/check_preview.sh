#!/usr/bin/env bash
# Checks that the pull request that became COMMIT had a preview of the test
# report, and that its last commit passed the job `report`.  Only there the
# open bugs are compared with config/test-report.json, and that job is not a
# required check: without this, a release that it rejected could be merged and
# published.
#
#   scripts/check_preview.sh COMMIT
#
# Needs gh, jq and GITHUB_REPOSITORY.
set -euo pipefail

fail() {
  echo "FAILED: $1" >&2
  exit 1
}
get() { gh api "repos/$GITHUB_REPOSITORY/$1"; }

commit=${1:?usage: scripts/check_preview.sh COMMIT}
head=$(get "commits/$commit/pulls" | jq --raw-output --arg commit "$commit" \
  'map(select(.merge_commit_sha == $commit and .merged_at)) | if length == 1 then .[0].head.sha else empty end')
[ -n "$head" ] || fail "$commit is not the merge of one pull request"

# A job that ran under another title passes without a report.
previews=$(get "actions/artifacts?name=test-report&per_page=100" |
  jq --arg head "$head" '[.artifacts[] | select(.workflow_run.head_sha == $head)] | length')
[ "$previews" != 0 ] || fail "the pull request had no test report at its last commit $head: revert the release and prepare it again"

results=$(get "commits/$head/check-runs?check_name=report&filter=latest" |
  jq --raw-output '[.check_runs[] | .conclusion // .status] | unique | join(", ")')
[ "$results" = success ] ||
  fail "the job report at the last commit $head of the pull request: ${results:-did not run}. If one still runs, wait; if an older run is red and a newer one green, run the job of the older one again; then run this job again. Otherwise revert the release and prepare it again"
echo "ok    the pull request passed the job report at $head"
