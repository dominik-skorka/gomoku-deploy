# Architecture

How the Gomoku website is put together and operated.  Each component has its
own repository, with the Dockerfile of its image; the
[README](../README.md#repositories) has the map of all of them and of their
documentation.  This repository says which versions of
them run together, and holds what belongs to none of them: Compose, the edge
proxy, the servers and levels of the website, and the documentation of the
whole.  Why: [ADR 0001](adr/0001-separate-repositories.md) and
[ADR 0004](adr/0004-entrance-to-the-project.md).  How to run it:
[README](../README.md#run-it).

## Goals

| Goal | How it is met |
|---|---|
| Runs on a laptop and on any host | One `compose.yaml`; the same images everywhere; the [hosted form](#the-hosted-form) needs nothing but images and variables |
| Modular, each part replaceable | Three images (`api-rust`, `web`, `edge`), each upgraded and restarted alone |
| Survives failures | Stateless API replicas; restart policies + healthchecks + autoheal; the proxy retries another replica |
| Scales | `docker compose up --scale api-rust=N`; the edge balances over every replica |
| Versioned | One manifest, `config/release.json`, names the version, commit and image of each component; the page and the server name their commit |
| Observable | `/healthz` per container, request IDs end to end |

## Components

```mermaid
flowchart LR
  subgraph Browser
    UI["React SPA<br/>game state + rules"]
  end
  subgraph Host["docker compose"]
    E["edge<br/>Caddy: TLS, routing,<br/>load balancing"]
    W["web<br/>Caddy: static files"]
    R["api-rust #1<br/>gomoku-rs: axum + brains"]
    R2["api-rust #N"]
    H["autoheal"]
  end
  UI -- "HTTPS /" --> E
  UI -- "HTTPS /v1/move" --> E
  E -- "/*" --> W
  E -- "/v1/*, /versions" --> R
  E -.-> R2
  H -. "restart if unhealthy" .-> R
  H -.-> W
```

| Component | Image | Technology | Responsibility |
|---|---|---|---|
| `web` | `gomoku-web` | React, built once into static files served by Caddy (`Dockerfile` of gomoku-web) | The game: board, rules and game state are in the browser |
| `api-rust` | `gomoku-api-rust` | Rust, axum (`Dockerfile` of gomoku-rs) | Asks an engine for a move (`POST /v1/move`); stateless |
| `edge` | `caddy`, or `gomoku-edge` on a host that runs images only | Caddy 2.11 | The only published port: TLS (automatic certificates), routing of `/v1`, load balancing, security headers, the client's address, and the files of `config/` |
| `autoheal` | `willfarrell/autoheal` | — | Restarts containers whose healthcheck turns `unhealthy` |

The path of a move from the browser to a server is drawn in
[WEB_ARCHITECTURE.md of gomoku-web](https://github.com/dominik-skorka/gomoku-web/blob/main/docs/WEB_ARCHITECTURE.md#a-move-end-to-end).

## Decisions

ADR-1, 1a, 2, 4 and 7 are about the page and are in
[gomoku-web](https://github.com/dominik-skorka/gomoku-web/blob/main/docs/WEB_ARCHITECTURE.md#decisions); the
numbers are from the time when all of them were in one document.  New
decisions about the deployment go to [adr/](adr/).

### ADR-3: Same origin through an edge proxy

**Decision.** Caddy serves the site and proxies `/v1/*` and `/versions` to the Rust
server on the same origin, with the path as it is.  Which routes the internet
gets, and until when `v1` may change:
[ADR 0007](adr/0007-public-api.md).

**Why.** No CORS configuration, one certificate, one place for security
headers.  Caddy obtains and renews TLS certificates by itself, so moving
from the laptop (`SITE_ADDRESS=:8080`) to a domain is one more Compose file
(`compose.https.yaml`).

**Client addresses.** The server counts its rate limits per client, whom the
edge names in `X-Forwarded-For`.  Caddy replaces that header when a client
sends it.  The server believes it only from private networks
(`GOMOKU_API__TRUSTED_PROXIES` in `compose.yaml`): if Docker is set up to use
other addresses, add them, or all players share one limit.

Another proxy in front of the edge, as hosts have, is named in
`TRUSTED_PROXIES`; without it all players share the limit of that proxy.  Keep
it to the proxy's addresses: whoever is in the list can invent a client.  The
edge reads `X-Forwarded-For` from the right, because a client may write its
left part itself, and passes exactly one address on.  So the server does not
have to know that proxy.

### ADR-5: Docker Compose, not Kubernetes

**Decision.** One Compose file for the laptop and for a single host.

**Why.** A few services do not justify a cluster's operating cost.  The
images are plain OCI images, so moving to Kubernetes, Fly.io or Cloud Run
later changes deployment files, not the application.

**Caveat.** Docker restarts a container when its process exits, not when
its healthcheck fails.  The `autoheal` container closes that gap; it needs
read access to the Docker socket, which is acceptable on a single-purpose
host.  A platform for containers restarts them itself and gives no socket;
there the site runs without `autoheal`, in its [hosted form](#the-hosted-form).

### ADR-6: Free-threaded Python in the API image

Without effect since version 0.8.0: the website has no Python server any more
([gomoku-deploy#97](https://github.com/dominik-skorka/gomoku-deploy/issues/97)).
The decision still holds for the image that `gomoku` publishes.

### ADR-8: Several API servers, chosen per level

**Decision.** `config/config.json` can list several servers; the shipped levels
play on the first, a player's own level may name another.  The
[page's part](https://github.com/dominik-skorka/gomoku-web/blob/main/docs/WEB_ARCHITECTURE.md#adr-8-several-api-servers-chosen-per-level)
describes the format and the alternatives.  Since version 0.8.0 there is only one,
the Rust server
([gomoku-deploy#97](https://github.com/dominik-skorka/gomoku-deploy/issues/97)).

**Why no Python server.**  The page has offered none of its engines since 0.6.0
([gomoku-deploy#87](https://github.com/dominik-skorka/gomoku-deploy/issues/87)),
because they need up to ten seconds for an easy move where the CPU is scarce
([gomoku-deploy#65](https://github.com/dominik-skorka/gomoku-deploy/issues/65)).
It was still started, deployed and checked, and it kept the API from changing.

**Consequences.**

- This repository pins each component, so the website changes only with a
  change here.  Following a default branch would change it unnoticed.
- The edge waits for the server to be healthy.  `/api` and
  `/api-rust`, the paths up to version 0.7.0, answer 404.
- An engine that exists only in Python, such as `mcts`, cannot be on the website.
- A level that a browser saved for a server that is not listed is hidden, not
  deleted.  A changed shipped level plays as shipped.
- The server has to serve the API that the pinned page expects
  ([checks](#checks-of-the-whole-site)).

## The two games

Versions after 0.7.0 offer gomoku and tic-tac-toe, chosen above the board.  The
levels of gomoku are in `config/levels-v1.json`.  Those of tic-tac-toe are not: they are
the values of the setting `strength` of the server's engine `tictactoe`, and the
page names them itself.  So a change of `config/` does not change them, and a
website needs a page and a server that both have the game.

## The hosted form

A host that runs containers may have no mounted files, no Docker socket and
a proxy of its own that ends TLS.  The site needs three images there: the two
of the components and `gomoku-edge` (`deploy/edge/Dockerfile`), which is the
Caddy of `compose.yaml` with the Caddyfile, `config/` and the updates of its
system inside.  Why:
[ADR 0003](adr/0003-hosted-form.md).  How a version gets to a host:
[DEPLOYMENT.md](DEPLOYMENT.md).

| Variable of the edge | Default | Meaning |
|---|---|---|
| `SITE_FORM` | `local` | `public` for the internet, see below.  With any other value the edge does not start |
| `TRUSTED_PROXIES` | empty | Addresses of the proxy in front, as ranges separated by spaces |
| `SITE_ADDRESS` | `:8080` | A domain name if the edge gets the certificate itself |
| `HSTS_SECONDS` | `86400` | How long a browser insists on HTTPS; it cannot be told to forget it at once |
| `DEFRAG_ENABLED` | empty | `true` turns the idle defragmentation of the start screen on, after 30 s if neither `DEFRAG_IDLE_SECONDS` nor `idleDefragSeconds` in `config/config.json` sets a time; `false` turns it off. Otherwise `idleDefragSeconds` counts, which is 0 (off) |
| `DEFRAG_IDLE_SECONDS` | empty | Seconds without activity until it starts, 0 (never) to 86400, in place of `idleDefragSeconds`. Any other value is ignored |
| `API_RUST_HOST`, `API_RUST_PORT` | `api-rust`, `8000` | The Rust server |
| `WEB_HOST`, `WEB_PORT` | `web`, `8080` | The page |

Leave out a variable to get its default: an empty one stays empty, and an empty
`HSTS_SECONDS` gives a header that browsers ignore.

The Rust server needs the addresses of the edge in `GOMOKU_API__TRUSTED_PROXIES`.
Only the edge may be reachable from outside.

`SITE_FORM=public` changes three things:

- **HTTPS only.**  A request that came over HTTP is redirected.  When the proxy
  in front ends TLS, it has to say so in `X-Forwarded-Proto: https`; if it does
  not, the redirect never ends, and no page is served without HTTPS unnoticed.
  Behind such a proxy `/healthz` answers over HTTP too, for the health check of
  the host; an edge with its own certificate redirects it as well.
- **HSTS**, over HTTPS only.
- **Open routes.**  Only those that the page uses: `POST /v1/move`,
  `GET /v1/brains`, `GET` and `POST /v1/brains/{name}/settings`.  All others
  of the API answer 404.  A page that
  needs another route needs it in the Caddyfile first.

In every form the page has a Content Security Policy: only its own files and
requests, and its one inline script by its hash.  The API has none: it
serves no pages.  When a new page has another
inline script, `scripts/check_site.sh` fails and names the new hash.

## Versioning

| Component | Version source | Where to see it |
|---|---|---|
| Website | `version` in `config/release.json`; between releases the next one with `-dev`; `X.Y.Z-nightly.YYYYMMDDTHHMM` for a [nightly version](#nightly-versions), `X.Y.Z-snapshot.YYYYMMDDTHHMM` for a [snapshot version](#snapshot-versions) | "About", `GET /config/release.json` |
| Web | `package.json` of gomoku-web + commit | "About", `GET /version.json` |
| API (server) | `Cargo.toml` of gomoku-rs | "About", `engine` in `GET /v1/brains/{name}/settings` |
| API (contract) | URL major version `v1` (AIP-185) | `API-Version` response header, `GET /versions` |
| Engines | The commit the server was built from | As for the server |
| Images | The digest in `config/release.json` | Column `IMAGE` of `docker compose ps`; the label `org.opencontainers.image.revision` has the commit |

### The manifest

`config/release.json` says which components make up the website
([ADR 0002](adr/0002-manifest-and-images-by-digest.md)).  For each one it has
the last release, the number of commits after it, the commit and the image with
its digest.  `compose.yaml` starts these images and `compose.build.yaml`
builds these commits.  Compose cannot read a manifest, so the values are
written in all three; `scripts/pin.sh` writes them and
`scripts/check_release.sh` compares them, with each other and with the
components and the registry.  `compose.build.yaml` has each commit twice, as
the source and as the `REVISION` the component tells: a build from GitHub has
no Git data to read it from.

A full version `X.Y.Z` has released components only; a pre-release may have
any commit of a default branch.  Once a version is published, its number stays
with exactly this content: a later change needs the next version with `-dev`.

### "About"

The first item in the footer of the page opens "About".  It asks each server
which commit it runs, compares it with `config/release.json`, and names every
component that differs or does not answer.  So a player can tell which version
runs, and the version leads to its release, from which the same website can be
started again.

What changed for players in each version is in `config/changelog.json`, in
English and Polish; the page shows it in a tab of "About" and
[describes its format](https://github.com/dominik-skorka/gomoku-web/blob/main/docs/WEB_ARCHITECTURE.md#components).
These are short texts of their own: `CHANGELOG.md` is in English and also for
those who run the site.  `scripts/check_release.sh` rejects a release without
them.  A page from before the tab ignores the file.

### Releases

The components and this repository, which stands for the whole website, publish
themselves: the last job of their CI calls the action
`actions/component-release` of this repository, so that the rules exist once.

- A merged pull request `chore(release): vX.Y.Z` becomes the tag and the GitHub
  Release of exactly that commit, after all other jobs passed.  Its text is the
  section of the version in `CHANGELOG.md`.
- Nothing else publishes, except the [nightly](#nightly-versions) and
  [snapshot versions](#snapshot-versions).  A commit with such a title whose sources or changelog
  do not fit fails; it does not publish something similar.
- On pull requests the action rejects a changed version under any other title,
  except the revert of a release that was not published.
- A failed or cancelled job can be run again on the same commit.
- A release of the website has its manifest attached, `release.json`, and its
  servers and levels, `config.json` and `levels-v1.json`, the same files as in the tag; with the
  images they are all that a deployment needs.  GitHub keeps such a release as
  a draft until the files are there: an immutable release takes no files afterwards.  A run that was stopped
  leaves the draft, and the next one replaces it.
- Every release of the website also has `gomoku-VERSION.yaml`, which starts it
  without this repository.  `scripts/standalone.sh` makes it from `compose.yaml`,
  with the image of the edge in place of the mounted files.  The job `release`
  makes it for every commit of `main`, so that a fault shows before a release,
  but attaches it only to a release.
- A full release of the website also has a test report, `test-report-X.Y.Z.md`
  and the same as PDF, and `test-results-X.Y.Z.zip`, made by the
  job `report`.  It stops a release that it rejects:
  [ADR 0008](adr/0008-test-report.md).
- One version is open at a time, and everything merged belongs to it.  A release is
  cut from the newest commit of a default branch, so a version that waits for
  its test by hand would stop all merges.  Therefore a full release begins only
  when Dominik has time: he tests the newest nightly or snapshot version, and
  then the components and the whole are released from the same code.
- Only here may an ordinary pull request change the version, and only to the
  next `X.Y.Z-dev`, which is never published, or by a revert back from it.

`actions/component-release/test.sh` tries these rules on temporary repositories
with a fake `gh`.

### Nightly versions

`.github/workflows/nightly.yml` publishes the newest state of everything for
tests, as a pre-release, on every evening on which something has changed that
the website runs ([ADR 0005](adr/0005-nightly-versions.md)).  It works in these
steps (`scripts/nightly.sh`):

1. `due`: it is between 22:00 and 12:00 in Warsaw, the evening has no version
   yet, and has not failed twice.  A run every hour asks this, because GitHub
   starts scheduled runs hours late.  A scheduled task of the project, outside
   this repository, starts the workflow by hand at 22:02; the hourly runs are
   the reserve.
2. `compose`: each component at its newest commit that has an image, committed on
   top of `main` to a temporary branch `nightly/…`.  The commit also puts an
   entry for the version first in `config/changelog.json`: the titles of the
   `feat` and `fix` commits of the components since the last full release, in
   English only.  If the registry does not show the image of a commit, an older
   commit is taken only when the check `publish-image` of that commit has not
   succeeded.  Otherwise the script asks for about a minute more, and then
   fails.
3. All checks of `ci.yml`, the same as for `main`.
4. `publish`: the image of the edge, the tag, and the release with its files:
   the manifest, `config.json`, `levels-v1.json` and `gomoku-VERSION.yaml`, as in
   every [release](#releases).
   The text lists the commits since the last full release.
5. `clean`: the temporary branch, and the releases and tags of nightly and
   snapshot versions older than 7 days.  The newest one of each kind stays until a full
   release follows it.

A run started by hand is a rehearsal: it composes and checks, but publishes and
deletes nothing, apart from its branch.  Without the mark at "rehearsal" it
publishes at any hour, also after two failures, if something has changed.  Until
22:00 it counts for the evening before, and an evening has only one version.
To stop nightly versions, disable the workflow on its page.

### Snapshot versions

`.github/workflows/snapshot.yml` publishes the same on demand, at any hour and as
often as wanted ([ADR 0006](adr/0006-snapshot-versions.md)).  It is started only
by hand, with "Run workflow", and uses the same script with `KIND=snapshot`.
The steps are those of a nightly version, without the evening: `due` always
wants one, and `compose` makes one even if nothing has changed.  With the mark at
"rehearsal" it publishes nothing.  Nightly versions do not know of snapshots.

### Images of the components

The action `actions/component-image` keeps the image of every commit of
a component's default branch in the GitHub Container Registry, because a second
build of the same commit gives another image: base images move.  `compose.yaml`
starts these images.

- The job that builds and checks the image saves it as a file of the run.  When
  all other checks have passed, a later job pushes that file as
  `sha-<commit>`; it does not build again.
- A release names the same image `X.Y.Z` as well, before the GitHub Release is
  created, and the text of the release says its digest.
- An image is never replaced: a rerun leaves it alone, and a version that is
  already another image fails.  An unclear answer of the registry also fails.
- So a number is used up once an image has it.  When a release fails after that,
  run its job again on the same commit, or revert it and release a newer
  version, not the same one.
- Images are never deleted, those of nightly and snapshot versions included.  A manifest of the whole may name one.

The image of the edge, `gomoku-edge`, is kept in the same way by the CI of this
repository: it is the one that the check of the hosted form has run, and a
release of the website names it by its own version.  The manifest does not name
it, because the image contains the manifest; the text of the release has its
digest.

`actions/component-image/test.sh` tries this with a registry in a container.

## Checks of the whole site

Each component tests itself, the page against a stubbed API.  What only shows
when they run together is checked here, in CI on every pull request:

- **Contract** (`scripts/check_contract.sh`): the page is built from a copy of
  the OpenAPI document, `openapi/v1.json` in gomoku-web.  oasdiff compares the
  copy at the pinned commit with the document of the running server, for the
  routes that the page uses.  A removed or newly required field fails; an added
  one passes, because the server is updated before the page.
- **Play** (`scripts/check_play.sh`, `tools/e2e/play_web.mjs`): Playwright plays
  the page on each level of `levels-v1.json`, then tic-tac-toe on its three
  levels, and compares "About" with the
  manifest. It also opens the page with
  levels saved for a server that is not listed. It keeps its own board and
  compares it with the one in every move request; the "human" plays the moves
  of `negamax` at depth 1. Engines have time limits, so it checks the rules and
  what is shown, not who wins, except that Hard must not lose at tic-tac-toe. The games run with raised rate limits, the last
  check with the normal ones. An error in the console fails the check, so
  a violation of the Content Security Policy does too.
- **Levels** (`tools/e2e/check_levels.mjs`, `scripts/check_release.sh`,
  `scripts/check_site.sh`): `levels-v1.json` is as its schema says, no `id` is used
  twice, and the running server takes the engine and settings of each level.
- **Hosted form** (`scripts/check_hosted.sh`): starts the images as plain
  containers, without Compose, mounts and Docker socket, the edge read-only and
  without capabilities, behind a second Caddy that ends TLS.  It checks HTTPS,
  the open and closed routes and the client's address, then
  plays the same games.
- **Deployment** (`scripts/test_deploy.sh`): brings two versions with different
  components to a stand-in for a host, goes back, and tries versions that cannot
  work: not published, without an edge, with a server that does not start, with
  an edge that shows another version.  It also goes from the published 0.6.0 to
  a version without the Python server, and back.

Apart from that, a daily run looks for known vulnerabilities
(`actions/known-vulnerabilities`): in the three images, in the crates of the Rust
server (its program does not name them, so from `Cargo.lock` of the commit in
`config/release.json`), and in the packages of the browser check.  It has two
sources.  osv-scanner asks the database [OSV](https://osv.dev); but in 2026 an advisory reached it a median of 11.5 days
after its author published it (32 advisories of 9 projects).  So the action also
reads the advisories in the repositories of the packages on GitHub, for PyPI, npm,
crates.io and Go modules on `github.com`.  Where OSV knows an advisory for a
package, OSV decides: its version ranges are data, those of the authors free
text.  Packages of Debian and Alpine, and those without a known repository, are
looked up only in OSV.  The Python in an image, such as that of `gomoku`, belongs to no package, so the
action starts it, reads its version and those of the OpenSSL and SQLite inside it,
and asks OSV for these releases of `python/cpython`, `openssl/openssl` and
`sqlite/sqlite`.  For SQLite it compares the version ranges in the entries itself: most
`3.x.y` are tagged on a branch, and OSV does not name those.  A repair that SQLite
took over into such a branch is not in the ranges, so it may be reported although it
is repaired.  Two gaps remain.  OSV may know a vulnerability but not its versions,
and then does not name it: for OpenSSL on 2026-12-26 that was so for 2 of the 72 that
[OpenSSL lists](https://openssl-library.org/news/vulnerabilities/) for 3.5.4, both of
low severity.  And the other libraries inside this Python are not checked, such as
Expat, zlib, Zstandard, xz, bzip2 and libffi, nor is what wheels bring along, such as
the OpenBLAS in NumPy.

An image fails only for a serious one with a fix.  OSV has no score for Go and
Python themselves; for these, OpenSSL and SQLite the highest rating by the author or in
[GitHub's database](https://github.com/advisories) counts, and one that nobody has
rated is treated as serious.  Debian leaves some open for months, and a check that
is always red would soon be ignored; those are listed.  Packages in a lock file fail for every one.
[What to do when it fails](DEPLOYMENT.md#when-the-daily-check-finds-a-vulnerability).

## Operating

| Task | Command |
|---|---|
| Status of every container | `docker compose ps` |
| Logs of one component | `docker compose logs -f api-rust` |
| Put the site on the internet from one machine | `SITE_ADDRESS=gomoku.example.com docker compose -f compose.yaml -f compose.https.yaml up -d` |
| Bring a version to a host, or go back | [DEPLOYMENT.md](DEPLOYMENT.md) |
| Restart one component | `docker compose restart api-rust` |
| Update one component | `scripts/pin.sh gomoku-web HEAD`, then `docker compose up -d` |
| Go back to the version before | `git revert` that change, then `docker compose up -d --remove-orphans --force-recreate` |
| Go back to a release | `git checkout v0.1.0`, then `docker compose up -d --remove-orphans --force-recreate`, which also stops services that this version does not have |
| Start the newest nightly version, or make a snapshot | [README](../README.md#try-the-newest-changes) |
| Update Caddy or autoheal | Change its tag and digest in `compose.yaml`, that of Caddy also in `compose.https.yaml` and `deploy/edge/Dockerfile` (`docker buildx imagetools inspect caddy:2.11-alpine`), then `docker compose up -d` |
| Run three replicas of the server | `docker compose up -d --scale api-rust=3` |

Rate limits are kept in each replica's memory, so with N replicas a client
can get up to N times the limit.  That is fine for abuse protection; a
shared limit would need Redis.
