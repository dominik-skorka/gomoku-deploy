# gomoku-deploy

Runs the Gomoku website: which versions of its components run together, the
proxy in front of them, and the levels the website offers.

| Component | Repository | Service |
|---|---|---|
| Page | [gomoku-web](https://github.com/dominik-skorka/gomoku-web) | `web` |
| Python engines and REST API | [gomoku](https://github.com/dominik-skorka/gomoku) | `api` |
| Rust engines, the same API | [gomoku-rs](https://github.com/dominik-skorka/gomoku-rs) | `api-rust` |
| Proxy (Caddy) and restarts of unhealthy containers | here | `edge`, `autoheal` |

Architecture, decisions and operating: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Run it

Needs Docker with Compose, and no checkout of the other repositories:

```bash
docker compose up --build
```

Then open <http://localhost:8080>.  The API's interactive docs are at
<http://localhost:8080/api/docs>.  The first build compiles both servers and
takes several minutes.

| Path | What |
|---|---|
| `compose.yaml` | The services and the pinned commit of each component |
| `compose.dev.yaml` | Publishes the ports of the two servers for development |
| `config/config.json` | The servers and levels the page offers |
| `deploy/edge/Caddyfile` | Routes, TLS, load balancing, security headers |
| `plugins/` | Plug-ins for the Python server ([README](plugins/README.md)) |
| `scripts/`, `tools/e2e/` | The checks that CI runs |
| `actions/component-image/` | GitHub action that keeps the checked image of every commit of the components |
| `actions/component-release/` | GitHub action that publishes the releases of the components |

## Take a newer version of a component

1. In `compose.yaml` replace its commit in both places: the build `context`
   and `REVISION`.
2. Check it:

   ```bash
   scripts/check_pins.sh
   docker compose build
   scripts/check_site.sh
   scripts/check_contract.sh
   scripts/check_play.sh
   ```

   | Script | Checks |
   |---|---|
   | `check_pins.sh` | Both places of each commit are the same |
   | `check_site.sh` | Starts the site: every service is healthy, each component names its commit, both servers answer a move |
   | `check_contract.sh` | The API of both running servers is what the page was built for; additions are allowed |
   | `check_play.sh` | In a browser: a whole game on each shipped level on each server, changed level settings, and the wait after too many requests |

   They need `curl` and `jq` and leave the site running. `check_play.sh` takes
   about two minutes, saves screenshots in `tools/e2e/screenshots`, and needs
   Node.js, pnpm and once:

   ```bash
   (cd tools/e2e && pnpm install && pnpm exec playwright install chromium)
   ```

   All of them also check a local checkout of a component
   ([below](#build-local-checkouts)); set the same variables for each command.
3. Open a pull request.  To go back, revert it.

## Change a level or a server

Edit `config/config.json` and refresh the browser: nothing has to be rebuilt.
The format is described in
[ADR-7 and ADR-8 of gomoku-web](https://github.com/dominik-skorka/gomoku-web/blob/main/docs/WEB_ARCHITECTURE.md#decisions).
"Export" in the page's level settings writes the levels of that browser as
such a file.

The texts come with the page's image.  To change them without a new image,
mount a directory with `en.json` and `pl.json` over `/srv/locales`.

## Build local checkouts

Each component can be built from a directory instead of its pinned commit, for
example to try a change before it is merged:

```bash
GOMOKU_WEB_CONTEXT=../gomoku-web docker compose up --build
```

The component then names that path as its version.  To see the commit
instead, with `-dirty` after local changes, set its `*_REVISION` to the output
of

```bash
git -C ../gomoku-web describe --always --abbrev=40 --dirty --exclude '*'
```

The page shows only the first 12 characters of its version; the label
`org.opencontainers.image.revision` of its image has all of it.

To develop the page with hot reload, publish the servers' ports and run
`pnpm dev` in `gomoku-web`:

```bash
docker compose -f compose.yaml -f compose.dev.yaml up --build api api-rust
```

Its proxy expects them there: `/api` at `127.0.0.1:8000` and `/api-rust` at
`127.0.0.1:8001`.

## Configuration

Set these variables in the shell or in a file `.env` next to `compose.yaml`
(ignored by Git).

| Variable | Default | Meaning |
|---|---|---|
| `HTTP_PORT` | `8080` | Port published on the host |
| `SITE_ADDRESS` | `:80` | Caddy site address; a domain name enables automatic HTTPS, which also needs ports 80 and 443 of the host published in `compose.yaml` |
| `GOMOKU_RATE_LIMIT_DEFAULT` | `240/minute` | Per-IP limit on every endpoint of both APIs, per server and replica |
| `GOMOKU_RATE_LIMIT_COMPUTE` | `60/minute` | Per-IP limit on `/v1/move` of both APIs, per server and replica |
| `GOMOKU_MAX_TIME_LIMIT_S` | `10` | Upper bound on a brain's think time per request in seconds, both APIs |
| `GOMOKU_LOGFIRE_SEND`, `LOGFIRE_TOKEN` | `false`, empty | `true` and a token ship the traces of the Python server to Logfire |
| `GOMOKU_CONTEXT`, `GOMOKU_RS_CONTEXT`, `GOMOKU_WEB_CONTEXT` | the pinned commit on GitHub | Source of a component: a directory or a Git URL |
| `GOMOKU_REVISION`, `GOMOKU_RS_REVISION`, `GOMOKU_WEB_REVISION` | the pinned commit, or the `*_CONTEXT` | Version a component names.  Every visitor can read it: set it when the `*_CONTEXT` is a URL with a password or token |
| `GOMOKU_PLUGINS`, `GOMOKU_PLUGINS_DIR` | empty, `./plugins` | [Plug-ins](plugins/README.md) of the Python server |
| `GOMOKU_REGISTRY` | `ghcr.io/dominik-skorka` | Registry in the image names (nothing is published yet) |
| `GOMOKU_VERSION`, `GOMOKU_RS_VERSION`, `GOMOKU_WEB_VERSION` | `dev` | Image tags to run |

## Building behind a TLS-intercepting proxy

The Dockerfiles of all three components accept an extra CA certificate as the
build secret `extra_ca`.  Add it in a file `compose.override.yaml`, for each
service that is built:

```yaml
services:
  api:
    build:
      secrets: [extra_ca]
secrets:
  extra_ca:
    file: /path/to/ca.pem
```
