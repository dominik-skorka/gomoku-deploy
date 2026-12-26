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


def vulnerabilities(program, version=None):
    """What OSV knows about a program, or about one release of it, by id."""
    repository, start, _ = PROGRAMS[program]
    found, page = {}, ""
    while page is not None:
        query = {"package": {"name": f"https://github.com/{repository}", "ecosystem": "GIT"}}
        if version:
            query["version"] = start + version
        answer = get(f"{OSV}/v1/query", {**query, "page_token": page} if page else query)[0]
        if not isinstance(answer, dict):
            raise Broken(f"{OSV}/v1/query: no answer for {program} {version or 'at all'}")
        found.update({entry["id"]: entry for entry in answer.get("vulns") or [] if not entry.get("withdrawn")})
        page = answer.get("next_page_token")
    return found


def ranges(entry, repository):
    """The ranges of versions in an entry of OSV: first one, last one, whether the last has the fix."""
    for affected in entry.get("affected") or []:
        for item in affected.get("ranges") or []:
            if item.get("repo", "").lower() != f"https://github.com/{repository}":
                continue
            events = (item.get("database_specific") or {}).get("extracted_events") or []
            # A list of ranges, or the events of a single one.
            for part in [event["range"] for event in events if "range" in event] or [events]:
                first = None
                for event in part:
                    (kind, version), *_ = event.items()
                    if not re.fullmatch(r"\d+(\.\d+)*", version):  # A commit.
                        first = None
                    elif kind == "introduced":
                        first = numbers(version)
                    elif first is not None and kind in ("fixed", "last_affected"):
                        yield first, numbers(version), kind == "fixed"


def in_ranges(program, entry, version):
    """Whether an entry of OSV covers a version, going by numbers.

    OSV finds the affected releases in the history of the repository.  SQLite tags
    most x.y.z on a branch and repairs on the trunk, so OSV does not name those.
    Where the entry does not say which release has the fix, the later ones of the
    last affected line count as affected.
    """
    repository, start, _ = PROGRAMS[program]
    ours = numbers(version)
    found = list(ranges(entry, repository))
    if not found:
        tags = [tag for affected in entry.get("affected") or [] for tag in affected.get("versions") or []]
        named = [numbers(tag.removeprefix(start)) for tag in tags if re.match(re.escape(start) + r"\d", tag)]
        found = [(min(named), max(named), False)] if named else [([0], [sys.maxsize], False)]
    return any(first <= ours and (ours < last if fixed else ours[:2] <= last[:2]) for first, last, fixed in found)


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

    entries = vulnerabilities(program) if program == "sqlite" else None
    if entries == {}:
        raise Broken(f"{OSV}/v1/query: nothing about {program}")

    def affecting(release):
        if entries is None:
            return vulnerabilities(program, release)
        return {number: entry for number, entry in entries.items() if in_ranges(program, entry, release)}

    found = {}
    for number, entry in affecting(version).items():
        aliases = entry.get("aliases") or []
        found[number] = {
            "id": number,
            "aliases": aliases,
            "package": program if program == "python" else f"python/{program}",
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
        still = affecting(release)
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
