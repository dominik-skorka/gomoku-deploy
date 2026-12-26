#!/usr/bin/env python3
"""Finds vulnerabilities that the authors of packages published themselves.

    authors.py RESULT

RESULT is the JSON of osv-scanner, with all packages.  OSV gets an advisory
days or weeks after its author publishes it, so this asks the repository of each
package on GitHub.  Prints JSON: `findings`, which the scanner did not report,
and `unchecked`, the packages without a repository that can be asked.

Names and version ranges in advisories are free text.  One that cannot be read
counts as a match, a range only if our version lacks a fix.  Where OSV knows the advisory and the
package, OSV decides.

Ends with an error when a service does not answer: then nothing is known.
Needs only Python itself.  GITHUB_TOKEN raises GitHub's limit from 60 to at least
1,000 requests an hour.
"""

import http.client
import json
import os
import re
import sys
import threading
import time
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor

GITHUB = os.environ.get("GITHUB_API_URL") or "https://api.github.com"
OSV = os.environ.get("OSV_URL") or "https://api.osv.dev"
PYPI = os.environ.get("PYPI_URL") or "https://pypi.org"
NPM = os.environ.get("NPM_URL") or "https://registry.npmjs.org"
CRATES = os.environ.get("CRATES_URL") or "https://crates.io"
TOKEN = os.environ.get("GITHUB_TOKEN", "")
PAUSE = float(os.environ.get("RETRY_PAUSE", "2"))

# The names of GitHub for the ecosystems of the scanner.
ECOSYSTEMS = {"pip": "PyPI", "npm": "npm", "go": "Go", "rust": "crates.io", "crates.io": "crates.io"}


class Broken(Exception):
    """The scan did not work."""


def get(url):
    """The JSON at `url` and the address of the next page; (None, None) if there is none."""
    headers = {"User-Agent": "known-vulnerabilities", "Accept": "application/json"}
    if TOKEN and url.startswith(GITHUB + "/"):
        headers["Authorization"] = f"Bearer {TOKEN}"
    for attempt in range(3):
        if attempt:
            time.sleep(PAUSE * attempt)
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers=headers), timeout=20) as answer:
                following = re.search(r'<([^>]+)>;\s*rel="next"', answer.headers.get("Link") or "")
                return json.load(answer), following and following[1]
        except urllib.error.HTTPError as error:
            if error.code in (404, 410):
                return None, None
            problem = f"status {error.code}"
            if error.headers.get("X-RateLimit-Remaining") == "0":
                problem += ", the limit of requests is used up"
            if error.code < 500 and error.code != 429:
                break
        except (OSError, http.client.HTTPException, ValueError) as error:
            problem = str(error) or type(error).__name__
    raise Broken(f"{url}: {problem}")


# --- Versions ---------------------------------------------------------------

VERSION = r"\d+(?:\.\d+)*(?:[-_.]?[A-Za-z][0-9A-Za-z.-]*|-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?"
WORDS = {"alpha": "a", "beta": "b", "c": "rc", "pre": "rc", "preview": "rc"}


def order(version):
    """A key that sorts versions of Python packages and semantic versions; None if unreadable."""
    text = version.strip().lower().removeprefix("v").split("+")[0]
    if not re.fullmatch(VERSION, text):
        return None
    release = re.match(r"[\d.]*\d", text)[0]
    rest = text[len(release) :]
    numbers = [int(number) for number in release.split(".")]
    while numbers and numbers[-1] == 0:
        numbers.pop()
    # In one place: "dev" < nothing more < a number < a word.
    parts = []
    for part in re.findall(r"\d+|[a-z]+", rest):
        if part == "x":  # "1.x" is not a version.
            return None
        if part == "dev":
            parts.append((0, 0, ""))
        elif part.isdigit():
            parts.append((2, int(part), ""))
        else:
            parts.append((3, 0, WORDS.get(part, part)))
    parts.append((1, 0, ""))
    stage = 1 if not rest else 2 if re.match(r"[-_.]?post", rest) else 0
    return numbers, stage, parts


COMPARATOR = re.compile(rf"(<=|>=|==|<|>|=)?\s*v?({VERSION})(?:\s*(>=|>)(?=\s*,))?(?=[\s,]|$)", re.IGNORECASE)
SPAN = re.compile(r"v?(\d+(?:\.\d+)+)\s*-\s*v?(\d+(?:\.\d+)+)", re.IGNORECASE)


def ranges(text):
    """Alternatives, each a list of (operator, key) that must all hold; None if unreadable.

    "< 1.2, >= 2.0, < 2.3" means two ranges, although a comma usually means "and".
    """
    found = []
    for part in re.split(r"\|\||;", text or ""):
        part = part.strip()
        span = SPAN.fullmatch(part)
        if span:
            part = f">= {span[1]}, <= {span[2]}"
        comparators, position = [], 0
        while position < len(part):
            match = COMPARATOR.match(part, position)
            if not match or (match[1] and match[3]):
                return None
            comparators.append((match[1] or match[3] or "=", order(match[2])))
            position = re.compile(r"[\s,]*").match(part, match.end()).end()
        if not comparators:
            return None
        lower = None
        for operator, key in comparators:
            if key is None:
                return None
            if operator in (">", ">="):
                if lower:
                    found.append([lower])
                lower = (operator, key)
            elif operator in ("<", "<="):
                if lower and key < lower[1]:
                    return None
                found.append([lower, (operator, key)] if lower else [(operator, key)])
                lower = None
            else:
                if lower:
                    return None
                found.append([("=", key)])
        if lower:
            found.append([lower])
    return found


def holds(key, operator, other):
    return {
        "<": key < other,
        "<=": key <= other,
        ">": key > other,
        ">=": key >= other,
    }.get(operator, key == other)


def fixes(text):
    """The versions with the fix: "0.14.3, 0.13.10", ">= 6.2.7, < 6.3.0" (only the first)."""
    return [match[2] for match in re.finditer(rf"(<=?)?\s*\bv?({VERSION})", text or "", re.IGNORECASE) if not match[1]]


def affected(version, text, fixed):
    key, alternatives = order(version), ranges(text)
    if key and alternatives:
        return any(all(holds(key, *comparator) for comparator in every) for every in alternatives)
    keys = [order(fix) for fix in fixed]
    return not (key and keys and all(keys) and key >= max(keys))


# --- Packages and their repositories ----------------------------------------


def readable_name(ecosystem, text):
    """The package that an author named; None if this is no name of a package.

    Real ones: "https://github.com/smallstep/certificates ( Go )".
    """
    text = re.sub(r"\(.*\)$|^https?://", "", (text or "").strip()).strip(" /")
    pattern = r"[\w-]+(\.[\w-]+)+/[\w./~-]+" if ecosystem == "Go" else r"(@[\w.~-]+/)?[\w.~-]+"
    return text if re.fullmatch(pattern, text) else None


def same_name(ecosystem, ours, theirs):
    if ecosystem == "PyPI" or ecosystem == "crates.io":
        ours, theirs = (re.sub(r"[-_.]+", "-", name) for name in (ours, theirs))
    ours, theirs = ours.lower(), theirs.lower()
    if ecosystem != "Go":
        return ours == theirs
    # An advisory may name a package in the module, or leave out its major version.
    module, major = re.fullmatch(r"(.*?)(/v\d+)?", ours).groups()
    if theirs != module and not theirs.startswith(module + "/"):
        return False
    other = re.match(r"/v\d+(?=/|$)", theirs[len(module) :])
    return not other or other[0] == major


def github(*addresses):
    """The first repository on GitHub that the addresses name, as "owner/name"."""
    for address in addresses:
        text = address if isinstance(address, str) else ""
        short = re.fullmatch(r"(?:github:)?([\w-]+/[\w.-]+)", text)
        match = short or re.search(r"\bgithub\.com[/:]([\w-]+/[\w.-]+)", text)
        if match and not match[1].startswith("sponsors/"):
            return match[1].removesuffix(".git").lower()
    return None


crates_lock = threading.Lock()


def repository(package):
    ecosystem, name, version = package
    if ecosystem == "Go":
        return github(name) if name.startswith("github.com/") else None
    if ecosystem == "PyPI":
        info = ((get(f"{PYPI}/pypi/{name}/{version}/json")[0] or {}).get("info")) or {}
        links = {key.lower(): url for key, url in (info.get("project_urls") or {}).items()}
        first = [url for key, url in links.items() if re.search(r"source|repo|code|github", key)]
        return github(*first, info.get("home_page"), *links.values())
    if ecosystem == "npm":
        data = get(f"{NPM}/{name}/{version}")[0] or {}
        source = data.get("repository")
        return github(source.get("url") if isinstance(source, dict) else source, data.get("homepage"))
    # https://crates.io/data-access: one request a second.
    with crates_lock:
        data = (get(f"{CRATES}/api/v1/crates/{name}")[0] or {}).get("crate") or {}
        time.sleep(min(PAUSE, 1))
    return github(data.get("repository"), data.get("homepage"))


def advisories(name):
    """The published advisories of a repository; None if there is no such repository."""
    url, found = f"{GITHUB}/repos/{name}/security-advisories?per_page=100", []
    while url:
        page, url = get(url)
        if page is None:
            return None
        if not isinstance(page, list) or not all(re.match("GHSA-", advisory["ghsa_id"]) for advisory in page):
            raise Broken(f"{GITHUB}/repos/{name}/security-advisories: an unknown form of answer")
        found += [advisory for advisory in page if advisory.get("state", "published") == "published"]
    return [advisory for advisory in found if not advisory.get("withdrawn_at")]


# --- Findings ---------------------------------------------------------------


def score(advisory):
    scores = [advisory.get("cvss"), *(advisory.get("cvss_severities") or {}).values()]
    return max((entry["score"] for entry in scores if entry and entry.get("score")), default=None)


def matches(package, advisory):
    """The fixed versions if the advisory concerns the package, else None."""
    ecosystem, name, version = package
    hit, fixed = False, set()
    # Without a product or a readable name, the advisory is about the whole repository.
    for entry in advisory.get("vulnerabilities") or [{}]:
        product = entry.get("package") or {}
        theirs = (product.get("ecosystem") or "other").lower()
        if theirs != "other" and ECOSYSTEMS.get(theirs) != ecosystem:
            continue
        named = readable_name(ecosystem, product.get("name"))
        if named and not same_name(ecosystem, name, named):
            continue
        patched = fixes(entry.get("patched_versions"))
        if affected(version, entry.get("vulnerable_version_range"), patched):
            hit = True
            fixed.update(patched)
    return sorted(fixed) if hit else None


def osv_decides(package, advisory):
    """Whether OSV knows the advisory for this package.  The scanner did not report it."""
    for name in (advisory["ghsa_id"], advisory.get("cve_id")):
        record = get(f"{OSV}/v1/vulns/{name}")[0] if name else None
        for entry in (record or {}).get("affected") or []:
            product = entry.get("package") or {}
            if product.get("ecosystem") == package[0] and same_name(package[0], package[1], product["name"]):
                return True
    return False


def main(path):
    with open(path, encoding="utf-8") as file:
        scanned = [package for result in json.load(file)["results"] for package in result["packages"]]
    known = {
        name
        for package in scanned
        for group in package.get("groups") or []
        for name in [*group["ids"], *(group.get("aliases") or [])]
    }
    packages = sorted(
        {
            (package["package"]["ecosystem"], package["package"]["name"], package["package"]["version"])
            for package in scanned
            if package["package"]["ecosystem"] in ECOSYSTEMS.values()
        }
    )
    with ThreadPoolExecutor(8) as pool:
        homes = dict(zip(packages, pool.map(repository, packages)))
        names = sorted({name for name in homes.values() if name})
        published = dict(zip(names, pool.map(advisories, names)))

    findings, unchecked = [], []
    for package in packages:
        found = published.get(homes[package])
        if found is None:
            unchecked.append(f"{package[1]} {package[2]}")
            continue
        for advisory in found:
            if known & {advisory["ghsa_id"], advisory.get("cve_id")}:
                continue
            fixed = matches(package, advisory)
            if fixed is None or osv_decides(package, advisory):
                continue
            findings.append(
                {
                    "id": advisory["ghsa_id"],
                    "aliases": [advisory["cve_id"]] if advisory.get("cve_id") else [],
                    "package": package[1],
                    "version": package[2],
                    "score": score(advisory),
                    "severity": advisory.get("severity"),
                    "fixed": fixed,
                    "source": "author",
                    "url": f"https://github.com/{homes[package]}/security/advisories/{advisory['ghsa_id']}",
                }
            )
    json.dump({"findings": findings, "unchecked": unchecked, "repositories": len(names)}, sys.stdout)


if __name__ == "__main__":
    try:
        main(sys.argv[1])
    except Broken as problem:
        sys.exit(str(problem))
