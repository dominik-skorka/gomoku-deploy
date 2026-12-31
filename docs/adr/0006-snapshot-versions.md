# ADR 0006: Snapshot versions on demand

- Status: Accepted (by Dominik on 2026-12-31, with the plan of #100)
- Issue: [#100](https://github.com/dominik-skorka/gomoku-deploy/issues/100)

## Context

A [nightly version](0005-nightly-versions.md) belongs to an evening, and an
evening has one.  By day there is usually none to get: on 2026-12-31 the file for
testing 0.6.0 had to be put together by hand, and its "About" could not name the
right version.  Dominik wants builds on demand, much like the nightly ones, with
"snapshot" in the name.

## Alternatives

| Option | Pros | Cons |
|---|---|---|
| A. A workflow of its own, with the script of the nightly versions | The hourly run cannot cancel a snapshot that waits; each can be disabled alone; one way to publish | Two similar workflow files |
| B. An input "kind" in `nightly.yml` | One file | Both kinds in one concurrency group and in one list of runs |
| C. Nightly versions also by day | Least code | No "snapshot" in the name; one could take the evening's place |

## Decision

Option A.

- The number is `X.Y.Z-snapshot.YYYYMMDDTHHMM`, with the time in Warsaw as in
  ADR 0005.  Its content, checks, files and changelog entry are those of a
  nightly version.
- Any number a day, at any hour, also when nothing has changed: somebody asked.
- The two kinds do not touch each other.  A nightly version is compared only with
  nightly and other versions, never with a snapshot, so a snapshot in the
  afternoon does not cost the evening its version.  A snapshot is compared with
  the newest version of any kind.
- Release and tag are deleted after 7 days; the newest snapshot stays until
  a full release follows it.  The workflows of both kinds delete the old ones of
  both, because nothing starts by itself for the snapshots.  Images stay.
- Each snapshot is published because Dominik asks for it.  His consent covers
  the later deletion, but no deployment.

## Consequences

- SemVer puts every snapshot after the nightly versions of the same X.Y.Z,
  whatever their times.  `scripts/deploy.sh` therefore compares their times.
- Only merged commits: the images of open pull requests are not published.
- If a snapshot and a nightly run delete old versions at the same moment, the
  job `clean` of one can fail; its next run finds the rest.

## Validation

`scripts/test_nightly.sh` tries both kinds, also on the same day, and
`scripts/test_deploy.sh` deploys one of each, forwards and back.
