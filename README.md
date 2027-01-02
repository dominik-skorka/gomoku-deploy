# Gomoku

Gomoku, or Five in a Row, against engines of our own: in the browser, in the
terminal, or engine against engine.  The project is spread over five
repositories, and **this one is its entrance**: it has the map and the
documentation of the whole, and it runs the website.

To play in the browser: [Run it](#run-it).  Something does not work?
[Report a problem](https://github.com/dominik-skorka/gomoku-deploy/issues/new?template=problem.yml),
also if you do not know which repository it belongs to.
A vulnerability is reported [privately](SECURITY.md).

## Repositories

| Repository | What it holds | Service of the website |
|---|---|---|
| **gomoku-deploy** (here) | The whole: which versions run together, the proxy (Caddy), the servers and levels of the website, releases, documentation about more than one component | `edge`, and `autoheal`, which restarts unhealthy containers |
| [gomoku](https://github.com/dominik-skorka/gomoku) | The engines in Python, the reference for the rules and the play of gomoku-rs, with a command line and a REST API of its own | none since version 0.8.0 |
| [gomoku-rs](https://github.com/dominik-skorka/gomoku-rs) | The port of the engines to Rust, with its own command line and REST API | `api-rust` |
| [gomoku-web](https://github.com/dominik-skorka/gomoku-web) | The page: board, rules, texts, level settings | `web` |
| [agents-config](https://github.com/dominik-skorka/agents-config) | Rules and skills for coding agents, shared with other projects | none |

```mermaid
flowchart LR
  PY["gomoku<br/>Python engines,<br/>the reference for rules and play"]
  subgraph components["Components of the website"]
    RS["gomoku-rs<br/>Rust engines and API"]
    WEB["gomoku-web<br/>the page"]
  end
  DEPLOY["gomoku-deploy<br/>the whole: manifest, proxy,<br/>levels, documentation"]
  SITE(["Gomoku website"])
  AGENTS["agents-config<br/>rules for coding agents"]

  PY -- "reference moves" --> RS
  RS -- "API contract" --> WEB
  RS -- "image" --> DEPLOY
  WEB -- "image" --> DEPLOY
  DEPLOY -- "runs" --> SITE
  AGENTS -. "AGENTS.md and skills" .-> components
  AGENTS -. "AGENTS.md and skills" .-> PY
  AGENTS -. "AGENTS.md and skills" .-> DEPLOY
```

A change of a component reaches the website when its version is
[changed here](#take-a-newer-version-of-a-component).  Which versions belong
together now is in [`config/release.json`](config/release.json); what changed
between them is in the [changelog](CHANGELOG.md).

## Documentation

| Question | Document |
|---|---|
| How is the website put together and operated? | [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) |
| How is it released, and how does a version get to a host? | [Releases](docs/ARCHITECTURE.md#releases), [docs/DEPLOYMENT.md](docs/DEPLOYMENT.md) |
| Why is the whole built this way? | [docs/adr/](docs/adr/) |
| How do I play in the terminal, or let engines play each other? | README of [gomoku](https://github.com/dominik-skorka/gomoku#cli-commands) or [gomoku-rs](https://github.com/dominik-skorka/gomoku-rs#usage) |
| How does an engine choose its move? | gomoku: [the brains](https://github.com/dominik-skorka/gomoku#ai-brains), [threats](https://github.com/dominik-skorka/gomoku/blob/master/docs/THREATS.md) and its [other documents](https://github.com/dominik-skorka/gomoku#documentation) |
| How do I write an engine? | [WRITING_A_BRAIN.md](https://github.com/dominik-skorka/gomoku/blob/master/docs/WRITING_A_BRAIN.md) of gomoku |
| How is the Rust port built, and where may it differ from Python? | [ARCHITECTURE.md](https://github.com/dominik-skorka/gomoku-rs/blob/main/docs/ARCHITECTURE.md) and [PARITY.md](https://github.com/dominik-skorka/gomoku-rs/blob/main/docs/PARITY.md) of gomoku-rs |
| What does the REST API look like? | [API.md](https://github.com/dominik-skorka/gomoku-rs/blob/main/docs/API.md) of gomoku-rs; a running site has it under `/v1`, its OpenAPI document at `/v1/openapi.json`. Its versions: [ADR 0007](docs/adr/0007-public-api.md) |
| How far apart are the difficulty levels, and how is that measured? | [docs/LEVELS.md](docs/LEVELS.md) |
| How does the page work? | [WEB_ARCHITECTURE.md](https://github.com/dominik-skorka/gomoku-web/blob/main/docs/WEB_ARCHITECTURE.md) of gomoku-web |
| What is in a saved game? | [RECORDING.md](https://github.com/dominik-skorka/gomoku/blob/master/packages/gomoku/docs/RECORDING.md) of gomoku |
| How do we work with coding agents? | `AGENTS.md` of this repository and of each component; its general part comes from [agents-config](https://github.com/dominik-skorka/agents-config) |

Where a new document belongs: about one component, in the repository of that
component; about more than one, or about the website as a whole, here in
`docs/`.

## Run it

Needs only Docker with Compose.  From 0.9.0 on every
[release](https://github.com/dominik-skorka/gomoku-deploy/releases) has one file
that starts it, `gomoku-VERSION.yaml`:

```bash
version=0.9.0
curl -fLO https://github.com/dominik-skorka/gomoku-deploy/releases/download/v$version/gomoku-$version.yaml
docker compose -f gomoku-$version.yaml up -d --remove-orphans
```

Then open <http://localhost:8080>.  Nothing is built: the first start downloads
the published images (`linux/amd64`), without a login.  The file takes the
[variables](#configuration) from the shell or from a `.env` beside it.  It also
updates a site that runs already, from an older file or from a clone with
`compose.yaml` alone, but without the `.env` and the changes in `config/` of that
clone.

The levels and the server of the page cannot be changed there.  For that, and
for a version before 0.9.0, use a clone of this repository:

```bash
docker compose up -d
```

| Path | What |
|---|---|
| `config/release.json` | The manifest: version of the website, and version, commit and image of each component. A running site shows it at `/config/release.json` |
| `config/changelog.json` | What changed for players in each version, in English and Polish, for "About" on the page |
| `compose.yaml` | The services and their images, each named by its digest |
| `compose.build.yaml` | Builds the components from source instead |
| `compose.https.yaml` | [The site on the internet](#on-the-internet) from one machine, with a certificate |
| `compose.dev.yaml` | Publishes the port of the server for development |
| `config/config.json` | The server that the page asks |
| `config/levels-v1.json` | The difficulty levels, for every client; its format: `levels-v1.schema.json` |
| `config/test-report.json` | What was tested by hand, known problems and what was not tested, for the [test report](docs/adr/0008-test-report.md) of a release |
| `deploy/edge/` | Proxy: routes, TLS, load balancing, security headers; and its image for hosts that run images only |
| `deploy/hosts/`, `scripts/deploy.sh` | [Deployment](docs/DEPLOYMENT.md) of a published version to a host |
| `scripts/`, `tools/e2e/` | The checks that CI runs |
| `actions/component-image/` | GitHub action that keeps the checked image of every commit of the components |
| `actions/known-vulnerabilities/` | GitHub action that looks for known vulnerabilities in images and lock files, in OSV and in the advisories of the packages' authors, the Python of an image with its OpenSSL and SQLite included |
| `actions/component-release/` | GitHub action that publishes the releases of the components and of the website |

## Start an earlier version

Every version has a tag and a
[release](https://github.com/dominik-skorka/gomoku-deploy/releases) with its
manifest.  From 0.8.0 on a full version also has a test report: what was
tested, known problems and what nobody tested.  It is `test-report-X.Y.Z.md`, and
the same as `test-report-X.Y.Z.pdf`; `test-results-X.Y.Z.zip` has every single
test (in 0.8.0 without the version, and without a PDF).  From 0.9.0 on
[its file](#run-it) starts it; for any version, so does a clone of the tag, with
exactly the images of that version:

```bash
git clone --branch v0.2.0 https://github.com/dominik-skorka/gomoku-deploy.git gomoku-0.2.0
cd gomoku-0.2.0
docker compose up -d
```

## Try the newest changes

On evenings after a change, after 22:00 in Warsaw, a nightly version with the newest
checked state of all components is published, for tests.  It has passed the same
checks as every release, but nobody has tried it.

A snapshot version is the same on demand, at any hour: start the workflow
[Snapshot](https://github.com/dominik-skorka/gomoku-deploy/actions/workflows/snapshot.yml)
with "Run workflow".  Its name has `snapshot` in place of `nightly`; everything
below is true of both.

Each has [one file](#run-it) that starts it, like every release.  The page of its
[release](https://github.com/dominik-skorka/gomoku-deploy/releases) has the
commands with its own name, such as:

```bash
curl -fLO https://github.com/dominik-skorka/gomoku-deploy/releases/download/v0.5.0-nightly.20261230T2213/gomoku-0.5.0-nightly.20261230T2213.yaml
docker compose -f gomoku-0.5.0-nightly.20261230T2213.yaml up -d
```

To change its levels, use a clone of this repository:

```bash
git fetch --prune --prune-tags origin
git checkout "$(git tag --list 'v*-nightly.*' 'v*-snapshot.*' --sort=-creatordate | head -n 1)"
docker compose up -d --remove-orphans --force-recreate
```

`--remove-orphans` stops services that the version does not have, and
`--force-recreate` starts the proxy with the routes of the version.  The first
command also removes tags that exist only in your clone, the deleted
versions among them.

The number ends in the day and the time in Warsaw at which the version was put
together.  "About" on the page names it, and its release lists what is new.  The
release is deleted after 7 days, so do not build on it.  To go back, in a clone:

```bash
git checkout main
docker compose up -d --remove-orphans --force-recreate
```

## Take a newer version of a component

1. Name the component and its commit or tag; `HEAD` is the newest commit of its
   default branch:

   ```bash
   scripts/pin.sh gomoku-web HEAD
   ```

   It writes the image, the commit and the version to `config/release.json`,
   `compose.yaml` and `compose.build.yaml`.  The commit needs an image, which
   the component's CI publishes when all its checks have passed.
2. Check it:

   ```bash
   scripts/check_release.sh
   scripts/check_site.sh
   scripts/check_contract.sh
   scripts/check_play.sh
   scripts/check_hosted.sh
   ```

   | Script | Checks |
   |---|---|
   | `check_release.sh` | The three files say the same, each commit is on the default branch of its component, its version is right, and its image was built from it; a full version has released components only |
   | `check_site.sh` | Starts the site: every service is healthy and runs the image of the manifest, each component names its commit, the server answers a move, also in tic-tac-toe if the version has it |
   | `check_contract.sh` | The API of the running server is what the page was built for; additions are allowed |
   | `check_hosted.sh` | The images alone, behind a proxy that ends TLS, as on a host: HTTPS, open routes, the limit of each client, then the games of `check_play.sh`.  Removes its containers |
   | `check_play.sh` | In a browser: "About" names the page and the servers that it offers, as in the manifest, a whole game on each shipped level and on each level of tic-tac-toe if the version has it, changed level settings, levels saved for a server that is no longer offered, and the wait after too many requests |

   They need `curl`, `jq`, `openssl` and Git.  `check_site.sh`,
   `check_contract.sh` and `check_play.sh` leave the site running.
   `check_play.sh` and `check_hosted.sh` take about two minutes each, save
   screenshots in `tools/e2e/screenshots`, and need Node.js, pnpm and once:

   ```bash
   (cd tools/e2e && pnpm install && pnpm exec playwright install chromium)
   ```

   All but the first also check a [build from source](#build-from-source).
3. Open a pull request.  To go back, revert it.

## Change a level or a server

Edit `config/levels-v1.json` for a level or `config/config.json` for a server, and
refresh the browser: nothing has to be rebuilt.  The format of the levels is in
[`levels-v1.schema.json`](config/levels-v1.schema.json)
([ADR 0009](docs/adr/0009-levels-file.md)), that of `config.json` in
[ADR-7 and ADR-8 of gomoku-web](https://github.com/dominik-skorka/gomoku-web/blob/main/docs/WEB_ARCHITECTURE.md#decisions).
"Export" in the page's level settings writes the levels of that browser as
a `levels-v1.json`.  How a changed level is measured: [docs/LEVELS.md](docs/LEVELS.md).

The start screen can turn into a disk being defragmented when it is left idle.
That is off by default.  To turn it on, after 30 s or after another time,
without editing the file:

```bash
DEFRAG_ENABLED=true docker compose up -d
DEFRAG_IDLE_SECONDS=120 docker compose up -d
```

The texts come with the page's image.  To change them without a new image,
mount a directory with `en.json` and `pl.json` over `/srv/locales`, readable
by the container's user 1000.

## On the internet

> [!WARNING]
> Not yet with `compose.https.yaml`: a stranger can keep its Caddy busy with a few
> connections ([GO-2026-7051](https://pkg.go.dev/vuln/GO-2026-7051)).  An official
> Caddy with the fix does not exist yet
> ([#55](https://github.com/dominik-skorka/gomoku-deploy/issues/55)).  Behind a
> proxy that ends TLS the site is not affected.

From one machine with a domain that leads to it, and ports 80 and 443 open:

```bash
SITE_ADDRESS=gomoku.example.com docker compose -f compose.yaml -f compose.https.yaml up -d
```

Caddy gets the certificate and renews it.  HTTP redirects to HTTPS, and only
the [public routes](docs/adr/0007-public-api.md) of the API are open.

If a proxy that ends TLS stands in front of the site, use `compose.yaml` alone
with `SITE_FORM=public` and the proxy's addresses in `TRUSTED_PROXIES`.  A host
that runs images only:
[the hosted form](docs/ARCHITECTURE.md#the-hosted-form), and how a version gets
there: [docs/DEPLOYMENT.md](docs/DEPLOYMENT.md).

## Build from source

`compose.build.yaml` builds the two components instead of starting their
published images.  Name it once per shell, so that every command and script
uses it:

```bash
export COMPOSE_FILE=compose.yaml:compose.build.yaml
docker compose up -d --build
```

The first build compiles the server and takes several minutes.  It uses the
same commits, but not the same base images: those have moved since the
published image was built.

Each component can also be built from a directory, for example to try a change
before it is merged:

```bash
GOMOKU_WEB_CONTEXT=../gomoku-web docker compose up -d --build web
```

The component then names that path as its version.  To see the commit
instead, with `-dirty` after local changes, set its `*_REVISION` to the output
of

```bash
git -C ../gomoku-web describe --always --abbrev=40 --dirty --exclude '*'
```

The page shows only the first 12 characters of its version; the label
`org.opencontainers.image.revision` of its image has all of it.

With `COMPOSE_FILE` set, Compose does not read a `compose.override.yaml` by
itself; add it to the list if you have one.  `unset COMPOSE_FILE` and
`docker compose up -d` go back to the published images.

To develop the page with hot reload, publish the server's port and run
`pnpm dev` in `gomoku-web`:

```bash
docker compose -f compose.yaml -f compose.dev.yaml up api-rust
```

To build it from source too, put `-f compose.build.yaml` before the last
file and add `--build`.  `pnpm dev` expects it there, at `127.0.0.1:8001`.

## Configuration

Set these variables in the shell or in a file `.env` next to `compose.yaml`
(ignored by Git).  The proxy runs as user 1000, not as root, and has to be able
to read `deploy/edge/Caddyfile` and `config/`: after a clone with a strict
`umask`, `chmod -R a+rX deploy config`.

| Variable | Default | Meaning |
|---|---|---|
| `HTTP_PORT` | `8080` | Port published on the host |
| `SITE_ADDRESS` | `:8080` | Caddy site address inside the container (`:80` up to version 0.1.0: remove that value).  A domain name enables automatic HTTPS and needs [`compose.https.yaml`](#on-the-internet) |
| `SITE_FORM` | `local` | `public`: HTTPS only, HSTS, and only the public routes of the API |
| `TRUSTED_PROXIES` | empty | Addresses of a proxy in front of the site, as ranges separated by spaces.  Whoever is in it can name any address as the client's |
| `HSTS_SECONDS` | `86400` | With `SITE_FORM=public`: how long a browser insists on HTTPS |
| `DEFRAG_ENABLED` | empty | `true` turns the idle defragmentation of the start screen on, after 30 s if nothing else sets the time; `false` turns it off, whatever else is set |
| `DEFRAG_IDLE_SECONDS` | empty | Seconds without activity until it starts, 0 (never) to 86400.  Enough to turn it on.  Empty or any other value: `idleDefragSeconds` in `config/config.json` counts, which is 0 |
| `GOMOKU_RATE_LIMIT_DEFAULT` | `240/minute` | Per-IP limit on every endpoint of the API, per replica |
| `GOMOKU_RATE_LIMIT_COMPUTE` | `60/minute` | Per-IP limit on `/v1/move`, per replica |
| `GOMOKU_MAX_TIME_LIMIT_S` | `10` | Upper bound on a brain's think time per request in seconds |
| `GOMOKU_RS_CONTEXT`, `GOMOKU_WEB_CONTEXT` | the pinned commit on GitHub | Only with `compose.build.yaml`: source of a component, a directory or a Git URL |
| `GOMOKU_RS_REVISION`, `GOMOKU_WEB_REVISION` | the pinned commit, or the `*_CONTEXT` | Only with `compose.build.yaml`: version a component names.  Every visitor can read it: set it when the `*_CONTEXT` is a URL with a password or token |

## Building behind a TLS-intercepting proxy

The Dockerfiles of both components accept an extra CA certificate as the
build secret `extra_ca`.  Add it in a file `compose.ca.yaml`, for each service
that is built:

```yaml
services:
  api-rust:
    build:
      secrets: [extra_ca]
secrets:
  extra_ca:
    file: /path/to/ca.pem
```

```bash
export COMPOSE_FILE=compose.yaml:compose.build.yaml:compose.ca.yaml
docker compose up -d --build
```

A file `compose.override.yaml` must not have a `build` section: Compose reads
it also when it starts the published images, which cannot be built.

## AI diligence statement

This project is developed with AI assistance, mainly Anthropic's Claude
(Claude Code). AI agents draft issues and plans, write most of the recent code,
tests and documentation, and review pull requests in a separate session.
Automated checks run on pull requests. The author sets the goals, accepts each
issue and pull request, and decides on releases. Acceptance does not mean that a
human has read every line. The author remains responsible for what is published
here.
