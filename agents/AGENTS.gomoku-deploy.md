# Project: Gomoku deployment (`dominik-skorka/gomoku-deploy`)

## P1. Repository

- Default branch: `main`. Do not rename it.
- Dominik's laptop: Ubuntu LTS, bash-compatible shell.
- Runs the Gomoku website from two components, each in its own repository with its own Dockerfile: `dominik-skorka/gomoku-rs` (Rust engines and REST API), `dominik-skorka/gomoku-web` (the page). `dominik-skorka/gomoku` (Python) is the reference for the engines and rules; the website does not run it (gomoku-deploy#97).

| Path | Responsibility |
|---|---|
| `config/release.json` | Manifest: version of the website; version, commit and image of each component |
| `config/changelog.json` | Changes of each version for players, in English and Polish, shown by the page; its format belongs to `gomoku-web` |
| `compose.yaml`, `compose.build.yaml`, `compose.dev.yaml`, `compose.https.yaml` | Services, images by digest, limits; build from source; port for development; one machine on the internet with its own certificate |
| `config/config.json`, `config/levels-v1.json` | Server of the website; levels for every client |
| `config/test-report.json` | Manual tests, known problems and gaps of a full release, for its test report (ADR 0008) |
| `deploy/edge/` | Caddyfile: routes, TLS, load balancing, security headers; Dockerfile: the same as an image for hosts that run images only |
| `deploy/hosts/`, `scripts/deploy.sh` | Deployment of a published version; one script per host (`docs/DEPLOYMENT.md`) |
| `scripts/`, `tools/e2e/` | Checks used by CI and by hand; the browser check |
| `actions/component-image/` | GitHub action with which the components publish the image of every commit of their default branch, and its tests (need Docker) |
| `actions/component-release/` | GitHub action with which the components and this repository check and publish their releases, and its tests |
| `actions/known-vulnerabilities/` | GitHub action that looks for known vulnerabilities in images and lock files (osv-scanner, `authors.py`, `gaps.py`), its exceptions and its tests (need Docker and network) |
| `README.md`, `docs/` | Entrance to the whole project: map of all repositories and of their documentation; architecture, operating, decisions |

Issues that are older than this repository are in `gomoku`. In new text write `gomoku#243`, not `#243`.

### Releases

Skills: `compose-release`, `publish-release`, `deploy-release`. The parent issue is dominik-skorka/gomoku-deploy#3.

- Version: that of the whole product, `version` in `config/release.json`. This repository has no other version. Between releases it is the next expected version with `-dev`, which is never published: the first PR after a release that changes a pin, `config/config.json`, Compose or the edge sets it.
- CI accepts a changed version only in a PR `chore(release): vX.Y.Z`, in the revert of one that was not published, to the next `-dev`, and in the revert of that. After a rename of the PR rerun the job `config`. The job `release` publishes; if it fails, rerun it on the same commit. Merge nothing else until the release is published: before that, CI does not notice a change under the same number. If the release has a development component, rerun `config` just before the merge; a tag that the commit got since then changes its version in the manifest.
- First release: 0.1.0.
- The highest matching row decides. Before 1.0.0 an incompatible change raises MINOR; Dominik decides on 1.0.0.

| Raises | Changes |
|---|---|
| MINOR | MINOR of any component since the last full release of the product; new or changed level, server or route |
| PATCH | Only PATCH changes of components; fix of Compose or the proxy |

A full release `X.Y.Z` pins released components only. A pre-release (`-beta.N`, `-rc.N`) may also pin a pre-release or any commit of a component's default branch that passed its required checks.

A nightly version `X.Y.Z-nightly.YYYYMMDDTHHMM` is made by `nightly.yml` without a release PR. Dominik gave a standing consent to publish it, only as a pre-release and only after all checks passed; it does not cover a deployment. A snapshot version `X.Y.Z-snapshot.YYYYMMDDTHHMM` is the same on demand: run `snapshot.yml` only when Dominik asks for one; that is the consent to publish it. Both workflows delete the release and the tag of nightly and snapshot versions older than 7 days, except the newest of each kind while no later full release exists; no other tag or release is ever deleted, and no image. He can withdraw the consent at any time: disable the workflow. No other version is published without the acceptance of its PR.

After publishing, check in addition that `release.json`, `config.json` and `levels-v1.json` attached to the release equal those in `config/` at the tag, that a full one has `test-report.md` and `test-results.zip`, that `ghcr.io/dominik-skorka/gomoku-edge:X.Y.Z` has the digest of `sha-<commit>` and of the release text, and that a fresh clone of the tag starts with `docker compose up -d` and passes `scripts/check_site.sh`.

## P2. Engineering conventions

- `gomoku` and the components pin `actions/component-release` and `actions/component-image` to one commit of `main`. After a change, update that commit in each of them.
- `gomoku` and `gomoku-web` pin `actions/known-vulnerabilities` in the same way, exceptions included. An exception in its `osv-scanner.toml` says why the vulnerability does not reach the website, or where it does, and ends after about three months. Dominik accepts each one.
- Never delete an image from GHCR: a release may need it.
- Documentation about more than one component belongs in `docs/` here, about one component in its repository. When a repository, or a document that the README lists, is added, moved or removed, update the map in the README.
- No component code here. A fault of the page or of a server is fixed in its repository; then its commit is changed here.
- Change a component only with `scripts/pin.sh COMPONENT COMMIT`, never by hand. Never pin a commit that exists only on a branch of an open PR.
- After a release, the first PR that changes Compose, `config/` or `deploy/` also sets the next `X.Y.Z-dev` with `date` null in `config/release.json`.
- A PR that changes a pinned commit lists what the component changed since the old one (link to the comparison on GitHub).
- If a new page breaks `tools/e2e/play_web.mjs` only because its texts or roles changed, change the script in the same PR. Never loosen a check of the rules, the board or the API to get green.
- The format of `config.json` belongs to `gomoku-web` (ADR-7 and ADR-8 there). A new field needs a pinned page that knows it. `levels-v1.json` gets only optional fields (ADR 0009).
- The site must run from images and environment variables alone (ADR 0003): what a host needs to change is a variable with the laptop's value as default. The public form opens only the API routes listed in ADR 0007.
- Only the edge publishes a port.
- A change of the services, or of the addresses in `config.json`, cuts the way back: `scripts/deploy.sh` then refuses older versions, and `scripts/go_back.sh` deploys them. `scripts/test_deploy.sh` has to try both ways over that change.
- Images of other projects have a version tag and a digest, actions a commit SHA. No secrets: tokens belong in `.env`, which Git ignores.

## P3. Checks

```bash
docker compose config --quiet
docker compose -f compose.yaml -f compose.dev.yaml config --quiet
docker compose -f compose.yaml -f compose.build.yaml config --quiet
SITE_ADDRESS=example.com docker compose -f compose.yaml -f compose.https.yaml config --quiet
docker compose run --rm --no-deps edge caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile
scripts/check_release.sh
scripts/test_release.sh
scripts/test_nightly.sh
scripts/test_test_report.py
scripts/test_levels.sh
shellcheck scripts/*.sh actions/*/*.sh deploy/hosts/*.sh
actions/component-release/test.sh
actions/component-image/test.sh
actions/known-vulnerabilities/test.sh
docker compose pull
scripts/check_site.sh
scripts/check_contract.sh
(cd tools/e2e && pnpm install --frozen-lockfile && pnpm exec playwright install chromium)
scripts/check_play.sh
docker compose down
scripts/check_hosted.sh
scripts/test_deploy.sh
(export COMPOSE_FILE=compose.yaml:compose.build.yaml && docker compose build && scripts/check_site.sh && docker compose down)
```

The scripts need `curl`, `jq`, `openssl` and a free port 8080 (or `HTTP_PORT`); `check_play.sh` and `check_hosted.sh` also Node.js and Chromium (`PW_CHROMIUM_PATH` names an installed one). Node and pnpm are not installed on Dominik's laptop: rely on CI for it there. If CI commands change, follow CI. If Docker or the network is unavailable, report `NOT RUN` and rely on GitHub Actions.

### CI map

| Workflow | Trigger | Runs |
|---|---|---|
| `ci.yml` | PR, push to `main`, manual | `config`: the version against the PR title, Compose and Caddyfile valid, the manifest against Compose, components and registry, `shellcheck`, tests of the scripts and of the actions; `site`: starts the published images and checks it through the edge, compares the APIs, plays in a browser; `hosted`: the images as plain containers behind a proxy that ends TLS, the same games, and `compose.https.yaml` with a local certificate; `deploy`: versions brought to a stand-in for a host, and back; `source`: builds the components from source and checks the site through the edge; `report` (after them, full releases only): makes the test report and fails if it says rejected; `publish-image` (push to `main` only, after all others): keeps the checked image of the edge; `release` (after it): publishes a merged `chore(release): vX.Y.Z` with its files and names the image |
| `nightly.yml` | hourly, manual (rehearsal) | Composes, checks with `ci.yml` and publishes a nightly version after 22:00 in Warsaw; deletes old ones |
| `snapshot.yml` | manual only | The same for a snapshot version, at any hour |
| `deploy.yml` | manual only | Brings a published version to a host, with the environment of that name |
| `vulnerabilities.yml` | PR, push to `main`, daily, manual | Known vulnerabilities in `tools/e2e` and in the edge image built from the commit; daily and by hand also in the published images of the components. Not a required check: a new entry in the database says nothing about the PR |

Required checks: read them from the live ruleset (`gh api repos/{owner}/{repo}/rulesets`) and `.github/workflows/`; verify them for the exact PR head being merged and for the merge commit.

## P4. Review checklist (in addition to section 6)

- Whether the pinned components fit together (API and `config.json`), and what each one changed.
- A port, volume or privilege that a service did not have before.
- Limits and security headers that got weaker.
- A changed level: played in the browser, on the server it names.
