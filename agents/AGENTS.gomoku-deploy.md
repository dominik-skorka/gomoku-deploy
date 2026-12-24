# Project: Gomoku deployment (`dominik-skorka/gomoku-deploy`)

## P1. Repository

- Default branch: `main`. Do not rename it.
- Dominik's laptop: Ubuntu LTS, bash-compatible shell.
- Runs the Gomoku website from three components, each in its own repository with its own Dockerfile: `dominik-skorka/gomoku` (Python engines and REST API), `dominik-skorka/gomoku-rs` (Rust, the same API), `dominik-skorka/gomoku-web` (the page).

| Path | Responsibility |
|---|---|
| `compose.yaml`, `compose.dev.yaml` | Services, pinned commits, limits; ports for development |
| `config/config.json` | Servers and levels of the website |
| `deploy/edge/Caddyfile` | Routes, TLS, load balancing, security headers |
| `plugins/` | Plug-ins for the Python server, not committed unless an issue says so |
| `scripts/`, `tools/e2e/` | Checks used by CI and by hand; the browser check |
| `docs/ARCHITECTURE.md`, `docs/adr/` | Architecture, operating, decisions |

Until sub-issue 4 of dominik-skorka/gomoku#265 a copy of Compose, the edge and the documentation is in `gomoku`. Change them only here.

Issues that are older than this repository are in `gomoku`. In new text write `gomoku#243`, not `#243`.

## P2. Engineering conventions

- No component code here. A fault of the page or of a server is fixed in its repository; then its commit is changed here.
- Pin a commit of the component's default branch, in both places (`context` and `REVISION`). Never pin a branch or a commit that exists only on a branch of an open PR.
- A PR that changes a pinned commit lists what the component changed since the old one (link to the comparison on GitHub).
- If a new page breaks `tools/e2e/play_web.mjs` only because its texts or roles changed, change the script in the same PR. Never loosen a check of the rules, the board or the API to get green.
- The format of `config.json` belongs to `gomoku-web` (ADR-7 and ADR-8 there). A new field needs a pinned page that knows it.
- The site must work when the Rust server is down. Only the edge publishes a port.
- Images of other projects have a version tag, actions a commit SHA. No secrets: tokens belong in `.env`, which Git ignores.

## P3. Checks

```bash
docker compose config --quiet
docker compose -f compose.yaml -f compose.dev.yaml config --quiet
docker compose run --rm --no-deps edge caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile
scripts/check_pins.sh
shellcheck scripts/*.sh
docker compose build
scripts/check_site.sh
scripts/check_contract.sh
(cd tools/e2e && pnpm install --frozen-lockfile && pnpm exec playwright install chromium)
scripts/check_play.sh
docker compose down
```

The scripts need `curl`, `jq` and a free port 8080 (or `HTTP_PORT`); `check_play.sh` also Node.js and Chromium (`PW_CHROMIUM_PATH` names an installed one). Node and pnpm are not installed on Dominik's laptop: rely on CI for it there. If CI commands change, follow CI. If Docker or the network is unavailable, report `NOT RUN` and rely on GitHub Actions.

### CI map

| Workflow | Trigger | Runs |
|---|---|---|
| `ci.yml` | PR, push to `main`, manual | `config`: Compose and Caddyfile valid, pinned commits, `shellcheck`; `site`: builds the images, starts the site and checks it through the edge, compares the API of both servers with the page's copy, plays in a browser on both |

Required checks: read them from the live ruleset (`gh api repos/{owner}/{repo}/rulesets`) and `.github/workflows/`; verify them for the exact accepted PR head and for the merge commit.

## P4. Review checklist (in addition to section 6)

- Both places of a pinned commit, and whether the three commits fit together (API and `config.json`).
- A port, volume or privilege that a service did not have before.
- Limits and security headers that got weaker.
- A changed level: played in the browser, on the server it names.
