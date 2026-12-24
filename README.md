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

The Compose setup in `gomoku` has the same project name and port: stop it
first.

| Path | What |
|---|---|
| `compose.yaml` | The services and the pinned commit of each component |
| `compose.dev.yaml` | Publishes the ports of the two servers for development |
| `config/config.json` | The servers and levels the page offers |
| `deploy/edge/Caddyfile` | Routes, TLS, load balancing, security headers |
| `plugins/` | Plug-ins for the Python server ([README](plugins/README.md)) |
| `scripts/` | The checks that CI runs |

## Take a newer version of a component

1. In `compose.yaml` replace its commit in both places: the build `context`
   and `REVISION`.
2. Check it:

   ```bash
   scripts/check_pins.sh
   docker compose build
   scripts/check_site.sh
   ```

   The last command starts the site, asks both servers for a move and leaves
   the site running (it needs `curl` and `jq`).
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
