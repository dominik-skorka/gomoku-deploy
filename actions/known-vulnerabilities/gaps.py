#!/usr/bin/env python3
"""Fills two gaps that osv-scanner leaves in its result.

    gaps.py RESULT AUTHORS [PROGRAM=VERSION...]

RESULT is the JSON of osv-scanner, AUTHORS that of authors.py, PROGRAM one of
`PROGRAMS`: the interpreter in an image and the libraries inside it.  Prints JSON:

- `ratings`: for each vulnerability without a score, the highest one that its
  author or GitHub's advisory database gives.  OSV has none for Go.
- `findings`: the vulnerabilities of each PROGRAM, which the scanner does not see
  when the interpreter is no package of the system.

Ends with an error when a service does not answer: then nothing is known.
"""

import json
import re
import sys

from authors import GITHUB, OSV, Broken, get, score

# Repository on GitHub, start of the tag of a release, and how many numbers of the
# version name the line in which a fix has to appear.  SQLite has only one line.
PROGRAMS = {
    "python": ("python/cpython", "v", 2),
    "openssl": ("openssl/openssl", "openssl-", 2),
    "sqlite": ("sqlite/sqlite", "version-", 1),
}
WORDS = {"low": 1, "medium": 4, "high": 7, "critical": 9}


def rating(ids, authors):
    """The highest rating of a vulnerability under all its ids; {} if there is none."""
    found = [entry for number in ids for entry in authors.get(number, [])]
    for number in ids:
        name = {"CVE": "cve_id", "GHSA": "ghsa_id"}.get(number.split("-")[0])
        # Without the type GitHub answers only with what it has reviewed.
        for kind in ("reviewed", "unreviewed") if name else ():
            page = get(f"{GITHUB}/advisories?{name}={number}&type={kind}")[0]
            if not isinstance(page, list):
                raise Broken(f"{GITHUB}/advisories: an unknown form of answer")
            found += page
    rated = [
        {"score": score(entry) or entry.get("score"), "severity": entry.get("severity")}
        for entry in found
        if not entry.get("withdrawn_at") and (score(entry) or entry.get("severity") in WORDS)
    ]
    return max(rated, key=lambda entry: entry["score"] or WORDS[entry["severity"]], default={})


def vulnerabilities(program, version):
    """What OSV knows about a release of a program, by id."""
    repository, start, _ = PROGRAMS[program]
    found, page = {}, ""
    while page is not None:
        query = {"package": {"name": f"https://github.com/{repository}", "ecosystem": "GIT"}, "version": start + version}
        answer = get(f"{OSV}/v1/query", {**query, "page_token": page} if page else query)[0]
        if not isinstance(answer, dict):
            raise Broken(f"{OSV}/v1/query: no answer for {start}{version}")
        found.update({entry["id"]: entry for entry in answer.get("vulns") or [] if not entry.get("withdrawn")})
        page = answer.get("next_page_token")
    return found


def releases(program, line):
    """The versions of a program that begin with `line`, those before a release included."""
    repository, start, _ = PROGRAMS[program]
    found, url = set(), f"{GITHUB}/repos/{repository}/git/matching-refs/tags/{start}{line}"
    while url:
        refs, url = get(url)
        found |= {ref["ref"].removeprefix(f"refs/tags/{start}") for ref in refs or []}
    return found


def numbers(version):
    return [int(number) for number in re.match(r"[\d.]*\d", version)[0].split(".")]


def findings(program, version, authors):
    """The findings for a program, in the form of authors.py."""
    if not re.match(r"\d+\.\d+\.\d", version):
        raise Broken(f"{program} {version}: an unknown form of version")
    known = releases(program, "".join(f"{number}." for number in numbers(version)[: PROGRAMS[program][2]]))
    # OSV answers "nothing" for a version that it does not know.
    if version not in known:
        raise Broken(f"{program} {version}: https://github.com/{PROGRAMS[program][0]} has no such release")
    final = {release for release in known if re.fullmatch(r"[\d.]*\d", release)}
    later = sorted((release for release in final - {version} if numbers(release) >= numbers(version)), key=numbers)

    found = {}
    for number, entry in vulnerabilities(program, version).items():
        aliases = entry.get("aliases") or []
        found[number] = {
            "id": number,
            "aliases": aliases,
            "package": program,
            "version": version,
            "score": None,
            "severity": None,
            **rating([number, *aliases], authors),
            "fixed": [],
            "source": "OSV",
            "url": f"https://osv.dev/vulnerability/{number}",
        }
    for release in later:
        if all(finding["fixed"] for finding in found.values()):
            break
        still = vulnerabilities(program, release)
        for number, finding in found.items():
            if not finding["fixed"] and number not in still:
                finding["fixed"] = [release]
    return list(found.values())


def main(result, authors, *programs):
    with open(result, encoding="utf-8") as file:
        packages = [package for source in json.load(file)["results"] for package in source["packages"]]
    with open(authors, encoding="utf-8") as file:
        rated = json.load(file)["ratings"]
    open_ones = {
        group["ids"][0]: sorted({*group["ids"], *(group.get("aliases") or [])})
        for package in packages
        for group in package.get("groups") or []
        if not group.get("max_severity")
    }
    ratings = {number: rating(ids, rated) for number, ids in open_ones.items()}
    found = [finding for program in programs for finding in findings(*program.split("="), rated)]
    json.dump({"ratings": ratings, "findings": found}, sys.stdout)


if __name__ == "__main__":
    try:
        main(*sys.argv[1:])
    except Broken as problem:
        sys.exit(str(problem))
