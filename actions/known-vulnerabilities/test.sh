#!/usr/bin/env bash
# Tests known-vulnerabilities.sh, authors.py and gaps.py: the rule with made-up results,
# the authors' advisories with saved answers, then the real scanner with a lock
# file that names an old package, and the real services.
#
#   actions/known-vulnerabilities/test.sh
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
script=$here/known-vulnerabilities.sh
work=$(mktemp -d)
server=
trap '[ -z "$server" ] || kill "$server"; rm -rf "$work"' EXIT
cd "$work"
mkdir bin
printf '# nothing\n' >none.toml
export EXCEPTIONS=$work/none.toml GITHUB_STEP_SUMMARY=$work/summary.md

passed=0
# expect STATUS TEXT NAME: the exit status of the script, and a part of what it says.
expect() {
  local status=0
  output=$("$script" 2>&1) || status=$?
  if [ "$status" != "$1" ] || [[ $output != *"$2"* ]]; then
    echo "FAILED: $3: expected $1 with '$2', got $status: $output" >&2
    exit 1
  fi
  passed=$((passed + 1))
  echo "ok    $3"
}

# In place of Docker: `run` answers with result.json and the status in `code`, for
# the interpreter of an image with the versions in `python`, if there is one.
cat >bin/docker <<'FAKE'
#!/bin/sh
case $1 in
  run) case " $* " in *" --entrypoint python "*) exec cat "$WORK/python" ;; esac
    cat "$WORK/result.json"; exit "$(cat "$WORK/code")" ;;
  image) [ "$3" != missing ] ;;
  pull) exit 1 ;;
esac
FAKE
chmod +x bin/docker
export WORK=$work
real=$PATH
PATH=$work/bin:$PATH

# result ECOSYSTEM SCORE FIXES: one package with one vulnerability; FIXES are
# ECOSYSTEM=VERSION, or ECOSYSTEM=VERSION=PACKAGE for the fix of another one.
result() {
  echo 1 >code
  jq --null-input --arg ecosystem "$1" --arg score "$2" --arg fixes "$3" '
    {results: [{source: {path: "/source/uv.lock"}, packages: [{
      package: {name: "thing", version: "1.0", ecosystem: $ecosystem},
      groups: [{ids: ["TEST-1"], max_severity: $score}],
      vulnerabilities: [{id: "TEST-1", affected:
        ([{package: {name: "thing", ecosystem: $ecosystem}, ranges: [{events: [{introduced: "0"}]}]}] +
         [$fixes | split(" ")[] | split("=") | {package: {name: (.[2] // "thing"), ecosystem: .[0]},
           ranges: [{events: [{introduced: "0"}, {fixed: .[1]}]}]}])}]
    }]}]}' >result.json
}

# In place of the registries, GitHub and OSV: answers with the file named by the
# path (with "/" as "_"), otherwise 404.  A file of the same name and ".status"
# has another status; ".next" names the next page.  `requests` lists the paths.
# For a question to OSV the version in it, if any, belongs to the path.
cat >server.py <<'SERVER'
import http.server, json, os

class Answers(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.answer(self.path.split("?per_page")[0])

    def do_POST(self):
        question = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        self.answer("/".join([self.path, question.get("version", ""), question.get("page_token", "")]))

    def answer(self, path):
        path = path.strip("/").replace("/", "_")
        with open("requests", "a") as file:
            print(path, self.headers.get("Authorization"), file=file)
        def read(end):
            return open("answers/" + path + end, "rb").read() if os.path.exists("answers/" + path + end) else None
        body = read("")
        self.send_response(int(read(".status") or (404 if body is None else 200)))
        if read(".status") == b"403\n":
            self.send_header("X-RateLimit-Remaining", "0")
        if read(".next"):
            self.send_header("Link", f'<http://127.0.0.1:{self.server.server_port}/{read(".next").decode().strip()}>; rel="next"')
        self.end_headers()
        self.wfile.write(body or b"{}")

    def log_message(self, *args):
        pass

server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Answers)
open("port", "w").write(str(server.server_port))
server.serve_forever()
SERVER
mkdir answers
python3 server.py &
server=$!
for _ in $(seq 50); do [ -s port ] && break; sleep 0.1; done
url=http://127.0.0.1:$(<port)
export GITHUB_API_URL=$url/github OSV_URL=$url/osv PYPI_URL=$url NPM_URL=$url/npm CRATES_URL=$url/crates RETRY_PAUSE=0

# tags REPOSITORY START LINE VERSION...: the releases of a program that begin with LINE.
tags() {
  printf "refs/tags/$2%s\n" "${@:4}" | jq --raw-input '{ref: .}' | jq --slurp . \
    >"answers/github_repos_${1/\//_}_git_matching-refs_tags_$2$3"
}
# interpreter VERSION TAG...: the Python in the image, and the releases of its line.
# release TAG [ID...]: what OSV knows about a release; the entries are in `known`.
known=answers/known
interpreter() {
  printf 'Python %s\nOpenSSL 3.5.99\nSQLite 3.99.0\n' "$1" >python
  tags python/cpython v "${1%.*}." "${@:2}"
}
release() {
  jq '{vulns: [.[] | select(.id | IN($ARGS.positional[]))]}' $known --args "${@:2}" >"answers/osv_v1_query_$1"
}
# rated NUMBER SCORE SEVERITY: GitHub's entry for it, which nobody there has reviewed.
rated() {
  local name=cve_id
  [[ $1 != GHSA-* ]] || name=ghsa_id
  echo '[]' >"answers/github_advisories?$name=$1&type=reviewed"
  jq --null-input --argjson score "$2" --arg severity "$3" '[{severity: $severity, withdrawn_at: null,
    cvss_severities: {cvss_v3: {score: null}, cvss_v4: {score: $score}}}]' >"answers/github_advisories?$name=$1&type=unreviewed"
}
# One without known vulnerabilities, for the tests of other things.
echo '[]' >$known
tags openssl/openssl openssl- 3.5. 3.5.99; release openssl-3.5.99
tags sqlite/sqlite version- 3. 3.99.0
echo '{"vulns": [{"id": "OLD", "affected": [{"versions": ["version-3.6.0"]}]}]}' >answers/osv_v1_query
interpreter 3.99.0 3.99.0; release v3.99.0

export IMAGE=some-image
result Debian:13 7.0 "Debian:13=1.1"; expect 1 "1 to repair" "an image: serious, with a fix"
[[ $(<summary.md) == *'**yes**'*TEST-1*thing\ 1.0*1.1* ]] || { echo "FAILED: the summary: $(<summary.md)" >&2 && exit 1; }
result Debian:13 9.8 ""; expect 0 "listed  TEST-1  9.8" "an image: serious, without a fix"
result Debian:13 9.8 "Debian:12=1.1"; expect 0 "fixed in: -" "an image: fixed only in another release of the system"
result Debian:13 6.9 "Debian:13=1.1"; expect 0 "listed  TEST-1  6.9" "an image: not serious"
result Go "" "Go=1.1"; expect 1 "repair  TEST-1  no score" "an image: nobody has rated it"
result Go "" ""; expect 0 "listed  TEST-1  no score" "an image: nobody has rated it, without a fix"
result Go 7.5 "Go=1.1"; expect 1 "1 to repair" "an image: a module of a program"
result Go 7.5 "Go=4.1=thing/v4"; expect 0 "fixed in: -" "an image: fixed only in a later major version, another module"
result Debian:13 7.5 "Debian:13=1.1=thing-13"; expect 0 "fixed in: -" "an image: only another package of the system is fixed"
# change FILTER: changes the made-up result.
change() { jq "$1" result.json >changed.json && mv changed.json result.json; }
unrated() { result Go "" "Go=1.1" && change '.results[0].packages[0].groups[0].aliases = ["CVE-1", "GHSA-1"]'; }
unrated
rated GHSA-1 null unknown
rated CVE-1 7.5 high; expect 1 "repair  TEST-1  7.5" "an image: GitHub rates it as serious"
rated CVE-1 6.1 medium; expect 0 "listed  TEST-1  6.1" "an image: GitHub rates it as not serious"
rated CVE-1 null medium; expect 0 "listed  TEST-1  medium" "an image: GitHub has a word instead of a score"
rated CVE-1 null unknown; expect 1 "repair  TEST-1  no score" "an image: GitHub knows it without a rating"
rated GHSA-1 null critical
rated CVE-1 6.1 medium; expect 1 "repair  TEST-1  critical" "an image: the highest of two ratings"
rated GHSA-1 null unknown
echo 500 >"answers/github_advisories?cve_id=CVE-1&type=unreviewed.status"
expect 2 "ratings or the vulnerabilities of Python and its libraries cannot be read" "an image: GitHub fails"
rm answers/github_advisories*
result Go 7.5 "Go=1.1"
change '.results[0].packages[0] |= (.groups[0].ids = ["ALIAS-1", "TEST-1"]
  | .vulnerabilities = [{id: "ALIAS-1", affected: []}] + .vulnerabilities)'
expect 1 "repair  ALIAS-1" "an image: the fix is known under the second name"
result Go 7.5 "Go=1.1"
change '.results[0].packages += [.results[0].packages[0] | .package.version = "0.9" | .groups[0].max_severity = "3.0"]'
expect 1 "repair  TEST-1  7.5" "an image: two packages, the higher score counts"

echo '{"results": [{"packages": [{"package": {"name": "thing", "version": "1.0", "ecosystem": "Go"}}]}]}' >result.json
echo 0 >code; expect 0 "1 packages, 0 known vulnerabilities" "an image: nothing found"
echo 127 >code; expect 2 "the scanner ended with 127" "the scanner fails"
echo 0 >code
echo '{"results": []}' >result.json; expect 2 "found no package" "no packages"
: >result.json; expect 2 "found no package" "no result"
echo 'not JSON' >result.json; expect 2 "found no package" "an unreadable result"
IMAGE=missing expect 2 "there is no image" "an image that does not exist"

# The Python of an image: five of the entries of the Python Software Foundation in
# OSV on 2026-12-26, with the ratings of GitHub.
jq --null-input '[["PSF-2026-29", "CVE-2026-0864"], ["PSF-2026-43", "CVE-2026-19445"], ["PSF-2026-47", "CVE-2026-103995"],
  ["PSF-2026-54", "CVE-2026-147483"], ["PSF-2026-56", "CVE-2026-19552"]] | map({id: .[0], aliases: [.[1]]})' >$known
rated CVE-2026-0864 4.1 medium
rated CVE-2026-19445 9.2 critical
rated CVE-2026-103995 2 low
rated CVE-2026-147483 6.9 medium
rated CVE-2026-19552 0 low
open=(PSF-2026-54 PSF-2026-56)
release v3.14.6 PSF-2026-29 PSF-2026-43 PSF-2026-47 "${open[@]}"
release v3.14.7 PSF-2026-43 PSF-2026-47 "${open[@]}"
for patch in 8 9 10; do release v3.14.$patch PSF-2026-47 "${open[@]}"; done
release v3.14.11 "${open[@]}"
releases=(3.14.0 3.14.0rc1 3.14.10 3.14.11 3.14.6 3.14.7 3.14.8 3.14.9)
echo 0 >code
echo '{"results": [{"packages": [{"package": {"name": "alone", "version": "1.0", "ecosystem": "PyPI"}}]}]}' >result.json
interpreter 3.14.6 "${releases[@]}"
expect 1 "repair  PSF-2026-43  9.2  python 3.14.6  source: OSV  fixed in: 3.14.8" "Python 3.14.6: serious, with a fix"
[[ $output == *"PSF-2026-47  2  python 3.14.6  source: OSV  fixed in: 3.14.11"*"5 known vulnerabilities, 1 to repair"* ]] ||
  { echo "FAILED: the others: $output" >&2 && exit 1; }
[[ $(<summary.md) == *"Python in the image: 3.14.6, with OpenSSL 3.5.99 and SQLite 3.99.0"* ]] || { echo "FAILED: the summary: $(<summary.md)" >&2 && exit 1; }
interpreter 3.14.11 "${releases[@]}"
expect 0 "2 known vulnerabilities, 0 to repair" "Python 3.14.11: two, without a fix"
echo '{"vulns": [], "next_page_token": "more"}' >answers/osv_v1_query_v3.14.11
jq '{vulns: [.[1]]}' $known >answers/osv_v1_query_v3.14.11_more
expect 0 "listed  PSF-2026-43  9.2  python 3.14.11" "Python: on the second page"
interpreter 3.14.12 "${releases[@]}"; expect 2 "has no such release" "Python: a version without a release"
interpreter 3.14.6; expect 2 "has no such release" "Python: a line without releases"
release v3.15.0rc1 PSF-2026-43; release v3.15.0 PSF-2026-43; release v3.15.1rc1; release v3.15.1
interpreter 3.15.0rc1 3.15.0 3.15.0rc1 3.15.1 3.15.1rc1
expect 1 "python 3.15.0rc1  source: OSV  fixed in: 3.15.1" "Python: a version before a release"
[[ $output != *3.15.1rc1* ]] || { echo "FAILED: a version before a release as the fix: $output" >&2 && exit 1; }
unreadable="the versions of Python and its libraries in some-image cannot be read"
echo 'Python 3' >python; expect 2 "$unreadable: Python 3" "Python: an unreadable version"
rm python; expect 2 "$unreadable" "Python: the interpreter does not start"
interpreter 3.14.6 "${releases[@]}"; rm answers/osv_v1_query_v3.14.6
expect 2 "vulnerabilities of Python and its libraries cannot be read" "Python: OSV does not answer"

# The libraries inside the Python: entries of OSV on 2026-12-26.
echo '[{"id": "CVE-2026-63073"}]' >$known
rated CVE-2026-63073 9.8 critical
rated CVE-2026-154739 8.5 high
interpreter 3.99.0 3.99.0
# libraries OPENSSL SQLITE: their versions in the image.
libraries() { printf '%s\n' "Python 3.99.0" "$1" "$2" >python; }
tags openssl/openssl openssl- 3.5. 3.5.0-beta1 3.5.0 3.5.10 3.5.6 3.5.7 3.5.8 3.5.99
release openssl-3.5.6 CVE-2026-63073; release openssl-3.5.7 CVE-2026-63073; release openssl-3.5.8
libraries "OpenSSL 3.5.6" "SQLite 3.99.0"
expect 1 "repair  CVE-2026-63073  9.8  python/openssl 3.5.6  source: OSV  fixed in: 3.5.8" "OpenSSL: serious, with a fix"
# SQLite: the ranges of five entries.  OSV names only the tags on the trunk.
jq --null-input '
  def entry($id; $versions; $events): {id: $id, affected: [{versions: ($versions | map("version-\(.)")),
    ranges: [{type: "GIT", repo: "https://github.com/sqlite/sqlite", events: [], database_specific: {extracted_events: $events}}]}]};
  def commit: {range: [{fixed: "2f98790dd224128726c92a5771334d50fbab5f3a"}], source: "REFERENCES_COMMIT"};
  {vulns: [
    entry("CVE-2026-154739"; ["3.54.0", "3.55.0"]; [{range: [{introduced: "0"}, {last_affected: "3.55.0"}]}, commit]),
    entry("CVE-2025-6965"; ["3.49.0", "3.50.0"]; [{range: [{introduced: "0"}, {fixed: "3.50.2"}]}]),
    entry("CVE-2026-156331"; []; [{range: [{introduced: "3.53.7"}, {fixed: "3.55.0"}]}, commit]),
    entry("CVE-2026-50812"; ["3.6.0", "3.8.11.1", "3.53.0"]; [commit]),
    entry("CVE-2026-51296"; []; [{introduced: "3.41.0"}, {last_affected: "3.41.0"}])]}' >answers/osv_v1_query
rated CVE-2025-6965 7.2 high
rated CVE-2026-156331 4.8 medium
rated CVE-2026-50812 5.5 medium
rated CVE-2026-51296 7.5 high
tags sqlite/sqlite version- 3. 3.4.0 3.41.0 3.49.1 3.50.0 3.50.2 3.53.0 3.53.4 3.53.7 3.54.0 3.55.0 3.55.1 3.99.0
# sqlite VERSION NUMBER...: the entries that are found for it, in the order of the log.
sqlite() {
  libraries "OpenSSL 3.5.99" "SQLite $1"
  local version=$1 status=0
  output=$("$script" 2>&1) || status=$?
  found=$(sed -nE 's/^(listed|repair)  (CVE-[^ ]+) .*fixed in: (.*)/\2=\3/p' <<<"$output" | sort | paste -sd ' ')
  [ "$found" = "${*:2}" ] || { echo "FAILED: SQLite $version: expected '${*:2}', got $status: $output" >&2 && exit 1; }
  passed=$((passed + 1))
  echo "ok    SQLite $version"
}
sqlite 3.49.1 CVE-2025-6965=3.50.2 CVE-2026-154739=3.99.0 CVE-2026-50812=3.54.0
sqlite 3.50.2 CVE-2026-154739=3.99.0 CVE-2026-50812=3.54.0
sqlite 3.53.4 CVE-2026-154739=3.99.0 CVE-2026-50812=3.54.0
sqlite 3.53.7 CVE-2026-154739=3.99.0 CVE-2026-156331=3.55.0 CVE-2026-50812=3.54.0
sqlite 3.41.0 CVE-2025-6965=3.50.2 CVE-2026-154739=3.99.0 CVE-2026-50812=3.54.0 CVE-2026-51296=3.49.1
sqlite 3.99.0
libraries "OpenSSL 3.5.99" "SQLite 3.49.1"
expect 1 "repair  CVE-2025-6965  7.2  python/sqlite 3.49.1  source: OSV  fixed in: 3.50.2" "SQLite: serious, with a fix"
tags sqlite/sqlite version- 3. 3.55.0 3.55.1
libraries "OpenSSL 3.5.99" "SQLite 3.55.0"
expect 0 "listed  CVE-2026-154739  8.5  python/sqlite 3.55.0  source: OSV  fixed in: -" "SQLite: a later release that may not have the fix"
[[ $output == *"Python in the image: 3.99.0, with OpenSSL 3.5.99 and SQLite 3.55.0"* ]] ||
  { echo "FAILED: the versions in the log: $output" >&2 && exit 1; }
sqlite 3.55.1 CVE-2026-154739=-
echo '{}' >answers/osv_v1_query; expect 2 "nothing about sqlite" "SQLite: OSV knows nothing at all"
echo '{"vulns": [{"id": "CVE-2026-50812"}]}' >answers/osv_v1_query
sqlite 3.55.1 CVE-2026-50812=-
tags sqlite/sqlite version- 3. 3.99.0
echo '{"vulns": [{"id": "OLD", "affected": [{"versions": ["version-3.6.0"]}]}]}' >answers/osv_v1_query
libraries "OpenSSL 3.5.100" "SQLite 3.99.0"; expect 2 "openssl/openssl has no such release" "OpenSSL: a version without a release"
libraries "OpenSSL 3.5.99" "SQLite 3.98.0"; expect 2 "sqlite/sqlite has no such release" "SQLite: a version without a release"
libraries "LibreSSL 4.2.0" "SQLite 3.99.0"; expect 2 "$unreadable" "OpenSSL: another library in its place"
libraries "OpenSSL 3" "SQLite 3.99.0"; expect 2 "$unreadable" "OpenSSL: an unreadable version"
libraries "OpenSSL 3.5.99" "SQLite "; expect 2 "$unreadable" "SQLite: an unreadable version"
# GitHub may answer in pages.
mv answers/github_repos_openssl_openssl_git_matching-refs_tags_openssl-3.5. answers/github_second
echo '[]' >answers/github_repos_openssl_openssl_git_matching-refs_tags_openssl-3.5.
echo github/second >answers/github_repos_openssl_openssl_git_matching-refs_tags_openssl-3.5..next
libraries "OpenSSL 3.5.99" "SQLite 3.99.0"; expect 0 "0 to repair" "OpenSSL: the release is on the second page"

unset IMAGE
expect 2 "name LOCKFILES or an IMAGE" "nothing to scan"
export LOCKFILES=uv.lock
expect 2 "there is no file" "a lock file that does not exist"
cat >uv.lock <<'LOCK'
version = 1
requires-python = ">=3.14"

[[package]]
name = "jinja2"
version = "2.4.1"
source = { registry = "https://pypi.org/simple" }
LOCK
result PyPI 3.1 ""; expect 1 "1 to repair" "a lock file: every vulnerability"

# --- The authors' advisories ---

# Our version, the range and the fixed versions of an advisory: is ours affected?
python3 - "$here" <<'VERSIONS'
import sys

sys.path.insert(0, sys.argv[1])
sys.dont_write_bytecode = True
from authors import affected, fixes, github, readable_name, same_major, same_name

for version, text, patched, expected in [
    ("2.8.0", ">=1.26.0, <2.8.1", "2.8.1", True),
    ("2.8.1", ">=1.26.0, <2.8.1", "2.8.1", False),
    ("1.25.9", ">=1.26.0, <2.8.1", "2.8.1", False),
    ("1.10.0", "< 1.9.0", "1.9.0", False),
    ("4.14.0", "= 4.14.0", "4.14.1", True),
    ("4.14", "= 4.14.0", "4.14.1", True),
    ("4.14.1", "= 4.14.0", "4.14.1", False),
    ("1.8.0", "1.7.0>=, < 1.24.0", "1.24.0", True),
    ("1.6.0", "1.7.0>=, < 1.24.0", "1.24.0", False),
    ("1.24.0", "1.7.0>=, < 1.24.0", "1.24.0", False),
    ("1.1", "1.0, 1.1, 1.3", "1.4", True),
    ("1.2", "1.0, 1.1, 1.3", "1.4", False),
    ("0.13.0", "0.12.0-0.14.2", "0.14.3, 0.13.10", True),
    ("0.14.3", "0.12.0-0.14.2", "0.14.3, 0.13.10", False),
    ("8.4.0-beta.1", "8.4.0-beta.1", "8.4.0-beta.2", True),
    ("8.4.0", "8.4.0-beta.1", "8.4.0-beta.2", False),
    ("8.4.0-beta.10", "< 8.4.0-beta.9", "", False),
    ("8.4.0-beta.10", "< 8.4.0", "", True),
    ("1.0rc1", "< 1.0", "", True),
    ("1.0.dev3", "< 1.0a1", "", True),
    ("1.0.post1", "<= 1.0", "", False),
    ("0.0.0-20240102030405-abcdef012345", "< 0.0.0-20250102030405-abcdef012345", "", True),
    # Several ranges with commas only, from an advisory of Vite.
    ("4.5.4", ">=2.9.18,<3.0.0,>=3.2.9,<4.0.0,>=4.5.3,<5.0.0,>=5.2.6,<=5.4.20", "5.4.21", True),
    ("4.5.2", ">=2.9.18,<3.0.0,>=3.2.9,<4.0.0,>=4.5.3,<5.0.0,>=5.2.6,<=5.4.20", "5.4.21", False),
    ("2.1", "< 1.2, >= 2.0, < 2.3", "2.3", True),
    ("1.0", "< 1.2 || >= 2.0, < 2.3", "2.3", True),
    ("1.5", "< 1.2 || >= 2.0, < 2.3", "2.3", False),
    ("9.0", ">= 2.0", "", True),
    ("1.5", "< 2.0, >= 1.0", "2.0", True),
    ("2.1", "< 2.0, >= 1.0", "2.0", False),
    ("0.1.5", "0.1.0-0.2.0, 0.3.0 - 0.4.0", "", True),
    ("0.2.5", "0.1.0-0.2.0, 0.3.0 - 0.4.0", "", False),
    ("8.4.0-canary-1a2b3c4d-20260101", "< 8.4.0-next.1", "", True),
    ("0.0.0-20240102030405-abcdef012345", "= 0.0.0-20240102030405-abcdef012345", "", True),
    # Unreadable: a match, unless ours has every fix.
    ("1.5", "all versions before the rewrite", "", True),
    ("1.5", "1.x", "2.0", True),
    ("2.0", "1.x", "2.0", False),
    ("1.5", "1.4.*", "1.4.9", False),
    ("1.5", "1.4.* and 1.5.*", "1.4.9, 1.5.2", True),
    ("1.5", None, None, True),
    ("1.5", "", "1.6", True),
    ("1.5", ">= 2, < 1", "", True),
    ("1.5", "!= 1.6", "", True),
    ("1.0.5", "1.0.0-beta.1-1.1.0", "", True),
    ("1.5", "1-2", "", True),
    ("1.5", "1.0-latest", "", True),
    ("2.0.0", "1.0.0-onwards", "", True),
    ("1.0.5", "< 1.0.0-1.1.0", "", True),
    ("1.5.0", "1.0.0-beta-onwards", "", True),
    ("1.5.0", "1.0.0-rc1-latest", "", True),
    ("1.5", "1.0-dev-and-later", "", True),
    ("1.5.0", "1.0.0-beta.1-v2", "", True),
    ("1.5.0", "1.0.0-beta" + "1" * 40 + "x", "", True),  # Must not take minutes.
    ("1.5.0", "1.0.0-beta" + "-20260101" * 40 + "x", "", True),  # The same.
    ("1.0.0", "1.0.0-rc.1, 1.0.0-beta-2, 1.0.0b3", "", False),
    ("unknown", "< 1.0", "1.0", True),
    ("6.2.8", "?", ">=6.2.7, <6.3.0", False),
]:
    got = affected(version, text, fixes(patched))
    if got != expected:
        sys.exit(f"FAILED: {version} in {text!r}, fixed in {patched!r}: {got}")
for ecosystem, ours, theirs, expected in [
    ("PyPI", "python-multipart", "Python_Multipart", True),
    ("PyPI", "httpx2", "httpx", False),
    ("npm", "@vitejs/plugin-react", "vite", False),
    ("Go", "github.com/a/b/v2", "github.com/a/b", True),
    ("Go", "github.com/a/b/v2", "github.com/a/b/v2/part", True),
    ("Go", "github.com/a/b/v2", "github.com/a/b/v3", False),
    ("Go", "github.com/a/b", "github.com/a/bc", False),
]:
    if same_name(ecosystem, ours, theirs) != expected:
        sys.exit(f"FAILED: the names {ours} and {theirs}")
for module, version, fix, expected in [
    ("github.com/a/b/v3", "3.0.5", "4.1.7", False),
    ("github.com/a/b/v3", "3.0.5", "3.0.6", True),
    ("github.com/a/b", "0.9.0", "1.0.0", True),
    ("github.com/a/b", "1.9.0", "2.0.0", False),
    ("github.com/docker/docker", "25.0.0+incompatible", "26.1.5", True),
    ("github.com/a/b", "(devel)", "2.0.0", True),
    ("github.com/a/b/v3", "(devel)", "4.0.0", False),
]:
    if same_major(module, version, fix) != expected:
        sys.exit(f"FAILED: {module} {version} fixed in {fix}")
for ecosystem, text, expected in [
    ("Go", "https://github.com/smallstep/certificates ( Go )", "github.com/smallstep/certificates"),
    ("Go", "https://github.com/smallstep/certificates", "github.com/smallstep/certificates"),
    ("Go", "certificates", None),
    ("npm", "@vitejs/plugin-react", "@vitejs/plugin-react"),
    ("npm", "vite (npm)", "vite"),
    ("PyPI", "urllib3 and others", None),
    ("PyPI", "", None),
    ("PyPI", None, None),
]:
    if readable_name(ecosystem, text) != expected:
        sys.exit(f"FAILED: the name {text!r}: {readable_name(ecosystem, text)}")
for address, expected in [
    ("git+https://github.com/Some/Thing.git", "some/thing"),
    ("git@github.com:some/thing.js.git", "some/thing.js"),
    ("github:some/thing", "some/thing"),
    ("https://github.com/some/thing/tree/main/part#readme", "some/thing"),
    ("https://github.com/sponsors/some", None),
    ("https://gitlab.com/some/thing", None),
    (None, None),
]:
    if github(address) != expected:
        sys.exit(f"FAILED: the repository of {address}: {github(address)}")
VERSIONS
echo "ok    versions, names and repositories"

# clean VERSION: OSV knows nothing about this version of urllib3.
clean() {
  echo 0 >code
  jq --null-input --arg version "$1" '{results: [{source: {path: "/source/uv.lock"},
    packages: [{package: {name: "urllib3", version: $version, ecosystem: "PyPI"}}]}]}' >result.json
  echo '{"info": {"project_urls": {"Funding": "https://github.com/sponsors/x", "Code": "https://github.com/urllib3/urllib3"}}}' \
    >"answers/pypi_urllib3_$1_json"
}
list=answers/github_repos_urllib3_urllib3_security-advisories
# advisory ID PACKAGE RANGE FIXED [SCORE]: one entry, as GitHub gives it.
advisory() {
  jq --null-input --arg id "$1" --arg name "$2" --arg range "$3" --arg fixed "$4" --arg score "${5:-8.2}" '{
    ghsa_id: $id, cve_id: "CVE-2026-141412", severity: "high", state: "published", withdrawn_at: null,
    vulnerabilities: [{package: {ecosystem: "pip", name: $name}, vulnerable_version_range: $range,
      patched_versions: (if $fixed == "" then null else $fixed end)}],
    cvss: {vector_string: null, score: null},
    cvss_severities: {cvss_v3: {score: null}, cvss_v4: {score: ($score | tonumber? // null)}}}'
}
# From https://github.com/urllib3/urllib3/security/advisories/GHSA-rhw4-jf8v-p749
real_one() { advisory GHSA-rhw4-jf8v-p749 urllib3 ">=1.26.0, <2.8.1" 2.8.1 "$@" | jq --slurp .; }

clean 2.8.0; real_one >$list
: >requests
GITHUB_TOKEN=secret expect 1 "repair  GHSA-rhw4-jf8v-p749  8.2  urllib3 2.8.0  source: author  fixed in: 2.8.1" "authors: urllib3 2.8.0"
[[ $(<requests) == *"github_repos_urllib3_urllib3_security-advisories Bearer secret"* ]] || { echo "FAILED: no token: $(<requests)" >&2 && exit 1; }
[ "$(grep -c secret requests)" = 1 ] || { echo "FAILED: the token went elsewhere: $(<requests)" >&2 && exit 1; }
[[ $(tail -5 summary.md) == *"| author | 8.2 |"* ]] || { echo "FAILED: the summary: $(<summary.md)" >&2 && exit 1; }
clean 2.8.1; expect 0 "0 known vulnerabilities" "authors: urllib3 2.8.1"

clean 2.8.0
advisory GHSA-rhw4-jf8v-p749 urllib3-extra "<2.8.1" 2.8.1 | jq --slurp . >$list
expect 0 "0 known vulnerabilities" "authors: another package of the same repository"
advisory GHSA-rhw4-jf8v-p749 urllib3 "<2.8.1" 2.8.1 | jq --slurp '.[0].vulnerabilities[0].package.ecosystem = "npm"' >$list
expect 0 "0 known vulnerabilities" "authors: the same name in another registry"
advisory GHSA-rhw4-jf8v-p749 urllib3 "<2.8.1" 2.8.1 | jq --slurp '.[0].vulnerabilities[0].package = null' >$list
expect 1 "GHSA-rhw4-jf8v-p749" "authors: an advisory that names no package"
advisory GHSA-rhw4-jf8v-p749 urllib3 "<2.8.1" 2.8.1 | jq --slurp '.[0].vulnerabilities = []' >$list
expect 1 "GHSA-rhw4-jf8v-p749" "authors: an advisory without details"
advisory GHSA-rhw4-jf8v-p749 "urllib3, all parts" "<2.8.1" 2.8.1 | jq --slurp . >$list
expect 1 "GHSA-rhw4-jf8v-p749" "authors: an unreadable name"
advisory GHSA-rhw4-jf8v-p749 urllib3 "see the text" "" | jq --slurp . >$list
expect 1 "GHSA-rhw4-jf8v-p749" "authors: an unreadable range"
advisory GHSA-rhw4-jf8v-p749 urllib3 "<2.8.1" 2.8.1 | jq --slurp '.[0].withdrawn_at = "2026-12-20T00:00:00Z"' >$list
expect 0 "0 known vulnerabilities" "authors: withdrawn"
echo '[]' >$list; echo github/page2 >$list.next; real_one >answers/github_page2
expect 1 "GHSA-rhw4-jf8v-p749" "authors: on the second page"
rm $list.next; real_one >$list

# Both sources.
osv=answers/osv_v1_vulns_GHSA-rhw4-jf8v-p749
echo '{"affected": [{"package": {"ecosystem": "PyPI", "name": "urllib3"}, "versions": ["2.7.0"]}]}' >$osv
expect 0 "0 known vulnerabilities" "authors: OSV knows it, and that this version is not affected"
echo '{"affected": [{"package": {"ecosystem": "PyPI", "name": "other"}, "versions": ["2.7.0"]}]}' >$osv
expect 1 "GHSA-rhw4-jf8v-p749" "authors: OSV knows it only for another package"
echo '{"affected": [{"package": {"ecosystem": "PyPI", "name": "urllib3"}}]}' >$osv
expect 1 "GHSA-rhw4-jf8v-p749" "authors: OSV knows it without versions"
rm $osv
echo 1 >code
jq '.results[0].packages[0] += {groups: [{ids: ["PYSEC-1"], aliases: ["CVE-2026-141412"], max_severity: "8.2"}],
  vulnerabilities: [{id: "PYSEC-1", affected: []}]}' result.json >changed.json && mv changed.json result.json
expect 1 ", 1 known vulnerabilities, 1 to repair" "both sources: reported once"
[[ $output == *"PYSEC-1  8.2  urllib3 2.8.0  source: OSV"* ]] || { echo "FAILED: the source: $output" >&2 && exit 1; }

# OSV has it without a score and only under the CVE number: the author's rating counts.
echo 1 >code
change '.results[0].packages[0].groups = [{ids: ["PYSEC-1"], aliases: ["CVE-2026-141412"]}]
  | .results[0].packages[0].vulnerabilities[0].affected = [{package: {name: "urllib3", ecosystem: "PyPI"},
    ranges: [{events: [{introduced: "0"}, {fixed: "2.8.1"}]}]}]'
rated CVE-2026-141412 2.0 low
LOCKFILES='' IMAGE=some-image expect 1 "repair  PYSEC-1  8.2" "both sources: the author rates it higher than GitHub"
rm answers/github_advisories*

# OSV has it only for another package, which has no fix.
clean 2.8.0
echo 1 >code
jq '.results[0].packages += [{package: {name: "other", version: "1.0", ecosystem: "PyPI"},
  groups: [{ids: ["PYSEC-1"], aliases: ["CVE-2026-141412"], max_severity: "8.2"}],
  vulnerabilities: [{id: "PYSEC-1", affected: []}]}]' result.json >changed.json && mv changed.json result.json
LOCKFILES='' IMAGE=some-image expect 1 \
  "repair  PYSEC-1  8.2  other 1.0, urllib3 2.8.0  source: OSV, author  fixed in: 2.8.1" "both sources: two packages, one known to OSV"
[[ $output == *", 1 known vulnerabilities, 1 to repair"* ]] || { echo "FAILED: reported twice: $output" >&2 && exit 1; }

# The rule for images.
unset LOCKFILES
export IMAGE=some-image
clean 2.8.0; expect 1 "1 to repair" "authors, an image: serious, with a fix"
real_one 6.9 >$list; expect 0 "listed  GHSA-rhw4-jf8v-p749  6.9" "authors, an image: not serious"
real_one none >$list; expect 1 "repair  GHSA-rhw4-jf8v-p749  high" "authors, an image: a word instead of a score"
advisory GHSA-rhw4-jf8v-p749 urllib3 ">=1" "" | jq --slurp . >$list
expect 0 "listed  GHSA-rhw4-jf8v-p749" "authors, an image: serious, without a fix"
unset IMAGE
export LOCKFILES=uv.lock

# Packages of the other registries, and those that nobody can look up.
echo 0 >code
jq --null-input '{results: [{source: {path: "/source/uv.lock"}, packages: ([
  ["@some/part", "1.0.0", "npm"], ["thing", "1.0.0", "crates.io"], ["github.com/some/tool/v2", "2.0.0", "Go"],
  ["golang.org/x/net", "0.1.0", "Go"], ["alone", "1.0", "PyPI"], ["gone", "1.0.0", "npm"], ["bash", "5", "Debian:13"]]
  | map({package: {name: .[0], version: .[1], ecosystem: .[2]}}))}]}' >result.json
echo '{"repository": {"url": "git+https://github.com/some/part.git"}}' >"answers/npm_@some_part_1.0.0"
echo '{"repository": "gone/gone"}' >answers/npm_gone_1.0.0
echo '{"crate": {"repository": "https://github.com/some/thing"}}' >answers/crates_api_v1_crates_thing
echo '{"info": {"project_urls": null, "home_page": "https://example.com"}}' >answers/pypi_alone_1.0_json
named() { advisory "$1" "$2" "$3" 9.0.0 | jq --slurp --arg ecosystem "$4" '.[0].cve_id = null | .[0].vulnerabilities[0].package.ecosystem = $ecosystem'; }
named GHSA-1 @some/part "< 9.0.0" npm >answers/github_repos_some_part_security-advisories
named GHSA-2 thing "< 9.0.0" rust >answers/github_repos_some_thing_security-advisories
named GHSA-3 github.com/some/tool/v2 "< 9.0.0" go >answers/github_repos_some_tool_security-advisories
expect 1 "7 packages, 3 known vulnerabilities, 3 to repair" "authors: npm, crates.io and Go"
[[ $output == *"only in OSV: golang.org/x/net 0.1.0, alone 1.0, gone 1.0.0"* ]] || { echo "FAILED: not listed: $output" >&2 && exit 1; }
[[ $(tail -3 summary.md) == *"(3): golang.org/x/net 0.1.0, alone 1.0, gone 1.0.0"* ]] || { echo "FAILED: the summary: $(<summary.md)" >&2 && exit 1; }

# OSV has it only under the name without the major version; the scanner misses that.
echo '{"affected": [{"package": {"ecosystem": "Go", "name": "github.com/some/tool"}, "versions": ["2.0.0"]}]}' \
  >answers/osv_v1_vulns_GHSA-3
named GHSA-3 github.com/some/tool "< 9.0.0" go >answers/github_repos_some_tool_security-advisories
expect 1 "repair  GHSA-3  8.2  github.com/some/tool/v2 2.0.0  source: author  fixed in: -" "authors: a Go module that OSV names otherwise"

# Links of a package that lead to other repositories.
clean 2.8.0; real_one >$list
links() { jq --null-input "{info: {project_urls: $1}}" >answers/pypi_urllib3_2.8.0_json; }
links '{"Code of Conduct": "https://github.com/some/.github", "Source": "https://github.com/urllib3/urllib3"}'
expect 1 "GHSA-rhw4-jf8v-p749" "authors: the link to the source, not to the code of conduct"
links '{"Theme": "https://github.com/some/thing", "Issues": "https://github.com/urllib3/urllib3/issues"}'
expect 1 "GHSA-rhw4-jf8v-p749" "authors: a link to the issues of a repository named after the package"
links '{"Theme": "https://github.com/some/thing"}'
expect 0 "only in OSV: urllib3 2.8.0" "authors: only a link to something else"

# A service that does not answer.
clean 2.8.0; real_one >$list
echo 403 >$list.status; expect 2 "status 403, the limit of requests is used up" "GitHub: the limit is used up"
for status in 401 429 500; do
  echo $status >$list.status; expect 2 "authors cannot be read" "GitHub answers with $status"
done
rm $list.status
echo 503 >answers/pypi_urllib3_2.8.0_json.status; expect 2 "status 503" "a registry fails"
rm answers/pypi_urllib3_2.8.0_json.status
echo 500 >$osv.status; expect 2 "status 500" "OSV fails"
rm $osv.status
echo 'not JSON' >$list; expect 2 "authors cannot be read" "GitHub answers without JSON"
echo '{"message": "hello"}' >$list; expect 2 "an unknown form of answer" "GitHub answers in another form"
echo '[{"id": 1}]' >$list; expect 2 "authors cannot be read" "an advisory without its number"
real_one >$list
GITHUB_API_URL=http://127.0.0.1:1 expect 2 "authors cannot be read" "no connection"

# exception LINE...: one entry with these lines.
exception() { printf '[[IgnoredVulns]]\n' >some.toml && printf '%s\n' "$@" >>some.toml; }
export EXCEPTIONS=$work/some.toml
id='id = "TEST-1"' day='effectiveUntil = 2999-01-01' reason='reason = "why"'
exception "$id" "$reason"; expect 2 "an exception has" "an exception without a day"
exception "$id" "$day"; expect 2 "an exception has" "an exception without a reason"
exception "$id" "$day" "$reason" '[[PackageOverrides]]' 'ignore = true'; expect 2 "an exception has" "an exception for a package"

# An exception counts for both sources, under each number of a vulnerability.
exception 'id = "GHSA-rhw4-jf8v-p749"' "$day" "$reason"; expect 0 "0 known vulnerabilities" "authors: an exception"
exception 'id = "CVE-2026-141412"' "$day" "$reason"; expect 0 "0 known vulnerabilities" "authors: an exception for the second number"
exception 'id = "GHSA-rhw4-jf8v-p749"' "effectiveUntil = $(date -u +%F)" "$reason"
expect 1 "GHSA-rhw4-jf8v-p749" "authors: an exception whose last day has come"
# OSV has two of the author under one number, for another package.
clean 2.8.0
echo 1 >code
change '.results[0].packages += [{package: {name: "other", version: "1.0", ecosystem: "PyPI"},
  groups: [{ids: ["PYSEC-1"], aliases: ["CVE-1", "CVE-2"], max_severity: "5.0"}], vulnerabilities: [{id: "PYSEC-1", affected: []}]}]'
real_one none | jq '[.[0] | (.ghsa_id = "GHSA-1" | .cve_id = "CVE-1"), (.ghsa_id = "GHSA-2" | .cve_id = "CVE-2")]' >$list
exception 'id = "GHSA-1"' "$day" "$reason"
expect 1 "other 1.0, urllib3 2.8.0" "both sources: an exception for one of two vulnerabilities"
LOCKFILES='' IMAGE=some-image expect 1 "repair  PYSEC-1  5.0" "both sources: serious for one of two packages"
result PyPI 3.1 ""
change '.results[0].packages[0].groups[0].aliases = ["ALIAS-1"]'
exception 'id = "ALIAS-1"' "$day" "$reason"; expect 0 "0 known vulnerabilities" "OSV: an exception for the second number"

# The real services.
unset GITHUB_API_URL OSV_URL PYPI_URL NPM_URL CRATES_URL RETRY_PAUSE
python3 - "$here" <<'SERVICES'
import sys

sys.path.insert(0, sys.argv[1])
sys.dont_write_bytecode = True
from authors import advisories, matches, osv_decides, repository
from gaps import findings, rating, vulnerabilities

for package, expected in [
    (("PyPI", "urllib3", "2.8.0"), "urllib3/urllib3"),
    (("npm", "vite", "7.0.0"), "vitejs/vite"),
    (("crates.io", "hyper", "1.0.0"), "hyperium/hyper"),
]:
    if repository(package) != expected:
        sys.exit(f"FAILED: the repository of {package}: {repository(package)}")
package = ("PyPI", "urllib3", "2.8.0")
found = {advisory["ghsa_id"]: advisory for advisory in advisories("urllib3/urllib3")}
if matches(package, found["GHSA-rhw4-jf8v-p749"]) != ["2.8.1"]:
    sys.exit("FAILED: the real advisory of urllib3")
if advisories("encode/starlette") is None:  # Moved to another owner.
    sys.exit("FAILED: a repository that moved")
old = ("PyPI", "jinja2", "2.4.1")
for program, number, version, repaired in [
    ("python", "PSF-2026-43", "3.14.6", "3.14.8"),
    ("openssl", "CVE-2026-63073", "3.5.7", "3.5.8"),
]:
    if number not in vulnerabilities(program, version) or number in vulnerabilities(program, repaired):
        sys.exit(f"FAILED: the real OSV for {program}")
if ["3.14.8"] not in [finding["fixed"] for finding in findings("python", "3.14.6", {})]:
    sys.exit("FAILED: the real releases of Python")
if ["3.5.10"] not in [finding["fixed"] for finding in findings("openssl", "3.5.9", {})]:
    sys.exit("FAILED: the real releases of OpenSSL")
# OSV does not name this release for it.
if ["3.50.2"] not in [finding["fixed"] for finding in findings("sqlite", "3.49.1", {}) if finding["id"] == "CVE-2025-6965"]:
    sys.exit("FAILED: the real releases or ranges of SQLite")
if rating(["CVE-2026-19445"], {}).get("severity") != "critical":
    sys.exit("FAILED: the real rating of GitHub")
if rating(["GHSA-8r7q-cvjq-x353"], {}).get("severity") is None or rating(["GHSA-rqrp-8cg2-5958"], {}):  # One that GitHub does not have.
    sys.exit("FAILED: the real rating of GitHub by its own number")
if not osv_decides(old, {"ghsa_id": "GHSA-8r7q-cvjq-x353"}) or osv_decides(old, {"ghsa_id": "GHSA-0000-0000-0000"}):
    sys.exit("FAILED: the real OSV")
SERVICES
echo "ok    the real registries, GitHub and OSV"

# The real scanner.  PYSEC-2014-8 is one of several in this version.
PATH=$real
EXCEPTIONS=$work/none.toml expect 1 "PYSEC-2014-8 " "the scanner finds an old package"
exception 'id = "PYSEC-2014-8"' "$day" "$reason"; expect 1 "to repair" "the scanner with an exception"
[[ $output != *"PYSEC-2014-8 "* ]] || { echo "FAILED: the exception has no effect: $output" >&2 && exit 1; }
exception 'id = "PYSEC-2014-8"' 'effectiveUntil = 2020-01-01' "$reason"; expect 1 "PYSEC-2014-8 " "an exception that has expired"
mkdir other && printf "lockfileVersion: '9.0'\n" >other/pnpm-lock.yaml
EXCEPTIONS=$work/none.toml LOCKFILES="uv.lock other/pnpm-lock.yaml" expect 2 "no package in other/pnpm-lock.yaml" \
  "one of two lock files without packages"
echo 'not a lock file' >uv.lock; expect 2 "the scanner ended with" "a broken lock file"
unset EXCEPTIONS
echo 'not a lock file' >uv.lock; expect 2 "the scanner ended with" "the exceptions of this repository are complete"

echo "ok $passed tests"
