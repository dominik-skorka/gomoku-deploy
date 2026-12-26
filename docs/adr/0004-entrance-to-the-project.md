# ADR 0004: This repository is the entrance to the whole project

- Status: Accepted (by Dominik on 2026-12-26)
- Issue: [#42](https://github.com/dominik-skorka/gomoku-deploy/issues/42)

## Context

Since [ADR 0001](0001-separate-repositories.md) the project has a repository
per component and this one for the deployment; the rules for coding agents are
in a fifth, `agents-config`.  Nobody could tell at first sight where to start,
or where documentation about more than one component belongs.

## Alternatives

| Option | Pros | Cons |
|---|---|---|
| A. Extend `gomoku-deploy` | It already joins the components: manifest, releases, architecture of the whole; nothing new to maintain | Its name does not say "start here" |
| B. A parent repository with the others as submodules | One clone gets everything | It names a commit of each component a second time, beside the manifest; every merge in a component needs another commit there; submodules need extra commands |
| C. A parent repository with documentation only | A name that says "start here" | A sixth repository; the documentation of the whole is apart from the files it describes, so a change of both needs two pull requests |
| D. One repository for everything | One place | Rejected in ADR 0001 |

## Decision

Option A.

- The README starts with the project: what it is, the map of the repositories,
  and which document answers which question.
- The README of every other repository links here directly below its
  introduction.
- Documentation about one component stays in its repository.  Documentation
  about more than one, or about the website as a whole, belongs in `docs/` here.

## Consequences

- The name stays `gomoku-deploy`.  A new name would touch the actions, pins and
  links in every repository.
- The map has to be updated when a repository or a listed document is added,
  moved or removed; the project part of `AGENTS.md` says so.  No check in CI
  finds a dead link.
- At run time a component still does not depend on the deployment.  Its README
  links here, and its CI already uses the actions of this repository.

## Validation

When the map was made, every link and anchor in it was followed.
