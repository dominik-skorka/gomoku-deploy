# ADR 0005: Nightly versions without a release pull request

- Status: Accepted (by Dominik on 2026-12-29, with the plan of #72)
- Issue: [#72](https://github.com/dominik-skorka/gomoku-deploy/issues/72)
- Versions on demand: [ADR 0006](0006-snapshot-versions.md)

## Context

Dominik wants to test the newest changes every evening.  Until now a component
reached the website only when somebody changed its pin or prepared a release,
and nothing was published without the acceptance of its pull request.

## Alternatives

| Option | Pros | Cons |
|---|---|---|
| A. A workflow composes a version outside `main`, checks it like `main` and publishes it as a pre-release | `main` and its version stay as they are; every evening can be started again by its number | A second way to publish |
| B. One moving `nightly` | One address, nothing to clean up | Yesterday's state is gone; releases here are immutable, so it could not be one |
| C. A pull request for every evening, merged automatically | No second way to publish | A commit a day on `main`, with a nightly version as its version; an exception from the acceptance of pull requests |

For the hour:

| Option | Pros | Cons |
|---|---|---|
| A. A run every hour, which works only between 22:00 and 12:00 in Warsaw and only until the evening has its version | Free; no secret; a run that is late or lost does not matter; summer time is right | Many short runs; not exactly 22:00 |
| B. One run at 22:00 | Simple | On 2026-12-27 and 2026-12-28 all nine scheduled runs of our repositories started 6.3 to 9.1 hours late |
| C. A clock outside GitHub | Closest to 22:00 | One more service, and a token that may start workflows |

## Decision

Option A in both.  Since 2026-12-29 also option C for the hour, by Dominik's
decision in #72: a scheduled task of the project, which needs no new service or
token, starts the workflow by hand at 22:02 in Warsaw.  The hourly runs stay as
the reserve, for example when the task cannot run.

- The number is `X.Y.Z-nightly.YYYYMMDDTHHMM`: the next expected version and the
  minute in Warsaw in which this one was composed (#78).  After midnight that is
  already the next day; the version still counts for the evening before.  With
  `T`, because SemVer allows no part such as `.0013`.  The number had only the
  day at first, and that form is still read.  Each component is at its newest commit that has an
  image, so whose own checks have passed.  An image that its CI has published,
  but the registry does not show, stops the version: a component must not be
  older without a word (#114).
- The commit has `main` as its parent and is on no branch for long; its tag
  keeps it.
- Dominik's consent to publish is a standing one.  It does not cover a
  deployment.  He withdraws it by disabling the workflow.
- Started by hand, a version may be published at any hour (#80).  Until 22:00
  it takes the place of the evening before, if that has none.
- "About" lists the changes of the version from the titles of the commits, in
  English also on the Polish page (#84).  Texts written by hand would need a new
  rule for every pull request in the components.
- Release and tag are deleted after 7 days.  The newest one stays until a full
  release follows it, for tests and to see whether something has changed.
  Images stay.
- One attached file starts the version with nothing but Docker (#76).  It is made
  from `compose.yaml`, so the services are described only once, and before the
  image of the edge gets its number: if it cannot be made, no number is lost.

## Consequences

- A tag can no longer be relied on for ever if it is a nightly one.  Its name is
  never used again: GitHub does not allow that for an immutable release.
- An evening has no version if nothing changed that the website runs, or if
  two scheduled runs failed, be it a check or an image that the registry hides.
- A second try has a number of its own.  So the image of the edge can have a
  number for which there is no release, if publishing failed after that step.
- A change that is merged after 22:00 may still get into that evening's version.
- GitHub stops the schedule after 60 days without a commit.

## Validation

- `scripts/test_nightly.sh` tries the hours, the composition, publishing and
  the clean-up with a registry in a container and a fake `gh`.
- The job `hosted` starts the site from such a file alone.
- The delay of the hourly runs after 22:00 is measured on the first seven
  evenings (#72).
