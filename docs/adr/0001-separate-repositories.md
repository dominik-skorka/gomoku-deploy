# ADR 0001: A repository per component and one for the deployment

- Status: Accepted (by Dominik on 2026-12-24)
- Issue: [gomoku#265](https://github.com/dominik-skorka/gomoku/issues/265)
- Since version 0.8.0 the website no longer runs the server of `gomoku`, so its
  components are `gomoku-rs` and `gomoku-web`
  ([gomoku-deploy#97](https://github.com/dominik-skorka/gomoku-deploy/issues/97))
- Note of 2027-01-01: the reference of the REST API is now the OpenAPI document
  of `gomoku-rs`, not the Python server
  ([gomoku-rs#163](https://github.com/dominik-skorka/gomoku-rs/issues/163)).
  Whether a change has to stay compatible within `v1` is decided by
  [ADR 0007](0007-public-api.md), not by the consequence below

## Context

The website began in `gomoku`, next to the Python engine: the page in `web/`,
Compose, the edge proxy and the documentation.  With `gomoku-rs` a second
server came that serves the same API from its own repository.  Since then the
Python repository has held parts that belong to neither engine: a change of
the page ran in the repository of the Python engine, and Compose built one
server from the checkout and the other from a pinned commit.

Of the 349 commits of `gomoku`, 40 changed the page, and 31 of these changed
nothing else.

## Alternatives

| Option | Pros | Cons |
|---|---|---|
| A. One new repository for page and deployment | One new place; a change of a level and of the page in one PR | The page and the operation of three components still share a repository; a release of the page is not separate from the deployment |
| B. `gomoku-web` and `gomoku-deploy` | Each component is built and tested alone; the deployment treats all three the same way | Two new repositories; a change across them needs several PRs |
| C. One repository for everything, `gomoku-rs` included | A change across components is one PR | Rust, Python and TypeScript tools and checks in one place; the Rust port was deliberately started apart |
| D. Leave it | No work | The problem stays |

## Decision

Option B.

- `gomoku` and `gomoku-rs`: engines, REST API and the Dockerfile of their image.
- `gomoku-web`: the page, its texts, its default configuration and its
  Dockerfile.
- `gomoku-deploy`: Compose, the edge proxy, the servers and levels of the
  website (`config/config.json`), and the pinned commit of each component.

A component does not know the deployment.  The only things they share are the
REST API `v1` (its reference is the Python server) and the format of
`config.json` (its reference is the page).

## Consequences

- A component reaches the website only when its commit is changed here.  This
  is an extra step, and it makes every change of the website visible and
  revertible.
- A change of the API starts in the servers and has to stay compatible within
  `v1`, because page and servers are updated one after another.
- Building the images needs GitHub, and the first build compiles both servers,
  until published images replace the builds.
- A shipped level is changed here.  `gomoku-web` keeps its own copy of
  `config.json`, used in development and when a deployment mounts none.

## Validation

- CI builds the three images from the pinned commits, starts the site and
  checks it through the edge (`scripts/check_site.sh`), compares the API of
  both servers with what the page expects (`scripts/check_contract.sh`) and
  plays on both in a browser (`scripts/check_play.sh`).
- `scripts/check_pins.sh` fails when the two places of a commit differ (now
  `scripts/check_release.sh`, see [ADR 0002](0002-manifest-and-images-by-digest.md)).
