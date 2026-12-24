# Architecture

How the Gomoku website is put together and operated.  Each component has its
own repository, with the Dockerfile of its image:
[gomoku](https://github.com/dominik-skorka/gomoku) (engines and REST API in Python),
[gomoku-rs](https://github.com/dominik-skorka/gomoku-rs) (the same in Rust) and
[gomoku-web](https://github.com/dominik-skorka/gomoku-web) (the page).  This repository says which versions of
them run together, and holds what belongs to none of them: Compose, the edge
proxy, and the servers and levels of the website.  Why:
[ADR 0001](adr/0001-separate-repositories.md).  How to run it:
[README.md](../README.md).

## Goals

| Goal | How it is met |
|---|---|
| Runs on a laptop and on any host | One `compose.yaml`; the same images everywhere |
| Modular, each part replaceable | Four images (`api`, `api-rust`, `web`, `edge`), each upgraded and restarted alone |
| Survives failures | Stateless API replicas; restart policies + healthchecks + autoheal; the proxy retries another replica |
| Scales | `docker compose up --scale api=N`; the edge balances over every replica |
| Versioned | One manifest, `config/release.json`, names the version, commit and image of each component; the page and both servers name their commit |
| Observable | `/healthz` per container, request IDs end to end, Logfire traces (see [DIAGNOSTICS](https://github.com/dominik-skorka/gomoku/blob/master/docs/DIAGNOSTICS.md)) |

## Components

```mermaid
flowchart LR
  subgraph Browser
    UI["React SPA<br/>game state + rules"]
  end
  subgraph Host["docker compose"]
    E["edge<br/>Caddy: TLS, routing,<br/>load balancing"]
    W["web<br/>Caddy: static files"]
    A1["api #1<br/>FastAPI + brains"]
    A2["api #N"]
    R["api-rust<br/>gomoku-rs: axum + brains"]
    H["autoheal"]
  end
  UI -- "HTTPS /" --> E
  UI -- "HTTPS /api/v1/move<br/>/api-rust/v1/move" --> E
  E -- "/*" --> W
  E -- "/api/* (prefix stripped)" --> A1
  E -.-> A2
  E -- "/api-rust/* (prefix stripped)" --> R
  H -. "restart if unhealthy" .-> A1
  H -.-> W
  H -.-> R
```

| Component | Image | Technology | Responsibility |
|---|---|---|---|
| `web` | `gomoku-web` | React, built once into static files served by Caddy (`Dockerfile` of gomoku-web) | The game: board, rules and game state are in the browser |
| `api` | `gomoku-api` | Python 3.14 free-threaded, FastAPI, uvicorn (`packages/gomoku-fastapi/Dockerfile` of gomoku) | Asks a brain for a move (`POST /v1/move`); stateless; Numba kernels precompiled in the image |
| `api-rust` | `gomoku-api-rust` | Rust, axum (`Dockerfile` of gomoku-rs) | The same API with the engines of the Rust port |
| `edge` | `caddy` | Caddy 2.11 | The only published port: TLS (automatic certificates), `/api` and `/api-rust` routing, load balancing, security headers |
| `autoheal` | `willfarrell/autoheal` | — | Restarts containers whose healthcheck turns `unhealthy` |

The path of a move from the browser to a server is drawn in
[WEB_ARCHITECTURE.md of gomoku-web](https://github.com/dominik-skorka/gomoku-web/blob/main/docs/WEB_ARCHITECTURE.md#a-move-end-to-end).

## Decisions

ADR-1, 1a, 2, 4 and 7 are about the page and are in
[gomoku-web](https://github.com/dominik-skorka/gomoku-web/blob/main/docs/WEB_ARCHITECTURE.md#decisions); the
numbers are from the time when all of them were in one document.  New
decisions about the deployment go to [adr/](adr/).

### ADR-3: Same origin through an edge proxy

**Decision.** Caddy serves the site and proxies `/api/*` to the API and
`/api-rust/*` to the Rust API on the same origin; uvicorn runs with
`--root-path /api`.

**Why.** No CORS configuration, one certificate, one place for security
headers.  Caddy obtains and renews TLS certificates by itself, so moving
from the laptop (`SITE_ADDRESS=:80`) to a domain is one variable.

**Client addresses.** Both APIs count their rate limits per client, whom the
edge names in `X-Forwarded-For`.  Caddy replaces that header when a client
sends it.  The Rust server believes it only from private networks
(`GOMOKU_API__TRUSTED_PROXIES` in `compose.yaml`): if Docker is set up to use
other addresses, add them, or all players share one limit.  Another proxy in
front of the edge needs `trusted_proxies` in the Caddyfile; keep it to that
proxy's address, and if the address is public, add it to the Rust server's
list too.

### ADR-5: Docker Compose, not Kubernetes

**Decision.** One Compose file for the laptop and for a single host.

**Why.** A few services do not justify a cluster's operating cost.  The
images are plain OCI images, so moving to Kubernetes, Fly.io or Cloud Run
later changes deployment files, not the application.

**Caveat.** Docker restarts a container when its process exits, not when
its healthcheck fails.  The `autoheal` container closes that gap; it needs
read access to the Docker socket, which is acceptable on a single-purpose
host.

### ADR-6: Free-threaded Python in the API image

**Decision.** The image runs CPython 3.14t (no GIL) installed by `uv`, and
uvicorn's pure-Python `h11` parser.

**Why.** It is the project's interpreter (`.python-version` of gomoku): brains that
probe in parallel really run in parallel.  `httptools` has not declared
free-threading support, and importing it would turn the GIL back on.

### ADR-8: Several API servers, chosen per level

**Decision.** Both servers always run, and `config/config.json` lists both.
A level names the server it plays on; the
[page's part](https://github.com/dominik-skorka/gomoku-web/blob/main/docs/WEB_ARCHITECTURE.md#adr-8-several-api-servers-chosen-per-level)
describes the format and the alternatives.

**Consequences.**

- This repository pins each component, so the website changes only with a
  change here.  Following a default branch would change it unnoticed.
- The edge does not wait for the Rust server to be healthy: the site works
  without it.
- Both servers have to serve the API that the pinned page expects
  ([checks](#checks-of-the-whole-site)).

## Versioning

| Component | Version source | Where to see it |
|---|---|---|
| Website | `version` in `config/release.json`; between releases the next one with `-dev` | "About", `GET /config/release.json` |
| Web | `package.json` of gomoku-web + commit | Page footer, "About", `GET /version.json` |
| API (server) | `packages/gomoku-fastapi/pyproject.toml` of gomoku | `info.version` in `GET /api/openapi.json` |
| API (contract) | URL major version `v1` (AIP-185) | `API-Version` response header, `GET /api/versions` |
| Engines | The commit each server was built from | "About", `engine` in `GET /api/v1/brains/{name}/settings` and under `/api-rust` |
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

The version in the footer of the page opens "About".  It asks each server
which commit it runs, compares it with `config/release.json`, and names every
component that differs or does not answer.  So a player can tell which version
runs, and the version leads to its release, from which the same website can be
started again.

### Releases

The components and this repository, which stands for the whole website, publish
themselves: the last job of their CI calls the action
`actions/component-release` of this repository, so that the rules exist once.

- A merged pull request `chore(release): vX.Y.Z` becomes the tag and the GitHub
  Release of exactly that commit, after all other jobs passed.  Its text is the
  section of the version in `CHANGELOG.md`.
- Nothing else publishes.  A commit with such a title whose sources or changelog
  do not fit fails; it does not publish something similar.
- On pull requests the action rejects a changed version under any other title,
  except the revert of a release that was not published.
- A failed or cancelled job can be run again on the same commit.
- A release of the website has its manifest attached, `release.json`, the same
  file as in the tag.  GitHub keeps such a release as a draft until the file is
  there: an immutable release takes no files afterwards.  A run that was stopped
  leaves the draft, and the next one replaces it.
- Only here may an ordinary pull request change the version, and only to the
  next `X.Y.Z-dev`, which is never published, or by a revert back from it.

`actions/component-release/test.sh` tries these rules on temporary repositories
with a fake `gh`.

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
- Images are never deleted.  A manifest of the whole may name one.

`actions/component-image/test.sh` tries this with a registry in a container.

## Checks of the whole site

Each component tests itself, the page against a stubbed API.  What only shows
when they run together is checked here, in CI on every pull request:

- **Contract** (`scripts/check_contract.sh`): the page is built from a copy of
  the OpenAPI document, `openapi/v1.json` in gomoku-web.  oasdiff compares the
  copy at the pinned commit with the document of each running server, for the
  routes that the page uses.  A removed or newly required field fails; an added
  one passes, because the servers are updated before the page.
- **Play** (`scripts/check_play.sh`, `tools/e2e/play_web.mjs`): Playwright plays
  the page against both servers and compares "About" with the manifest. The
  shipped levels all play on one server, so the script gives its own browser a
  `config.json` with each level on each server. It keeps its own board and
  compares it with the one in every move request; the "human" plays the moves
  of `negamax` at depth 1. Engines have time limits, so it checks the rules and
  what is shown, not who wins. The games run with raised rate limits, the last
  check with the normal ones.

## Operating

| Task | Command |
|---|---|
| Status of every container | `docker compose ps` |
| Logs of one component | `docker compose logs -f api` |
| Restart one component | `docker compose restart api` |
| Update one component | `scripts/pin.sh gomoku-web HEAD`, then `docker compose up -d` |
| Go back to the version before | `git revert` that change, then `docker compose up -d` |
| Go back to a release | `git checkout v0.1.0`, then `docker compose up -d` |
| Update Caddy or autoheal | Change its tag and digest in `compose.yaml` (`docker buildx imagetools inspect caddy:2.11-alpine`), then `docker compose up -d` |
| Run without the Rust engine | `docker compose stop api-rust` |
| Run three replicas of the Python server | `docker compose up -d --scale api=3` |

Rate limits are kept in each replica's memory, so with N replicas a client
can get up to N times the limit.  That is fine for abuse protection; a
shared limit would need Redis.
