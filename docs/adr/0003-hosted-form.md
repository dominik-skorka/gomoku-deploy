# ADR 0003: The hosted form of the website

- Status: Accepted (by Dominik on 2026-12-25, with the plan of #28)
- Issue: [#28](https://github.com/dominik-skorka/gomoku-deploy/issues/28), part of
  [gomoku#112](https://github.com/dominik-skorka/gomoku/issues/112)

## Context

The website ran only with Compose on one machine: `web` and `edge` needed files
of this repository, `autoheal` the Docker socket.  It is to run on a container
platform, whose details are not known yet.  Such a platform may offer neither
mounts nor the socket, and usually ends TLS in a proxy of its own.  On the
internet the site also needs HTTPS, a limit for each client that cannot be
avoided, and no more open routes than it uses.

## Alternatives

| Option | Pros | Cons |
|---|---|---|
| A. An image of the edge for hosts; Compose mounts the same files into the published Caddy image | Nothing is built on the laptop, a tag starts exactly the same images, an edit of `config/` is seen at once | Two ways to start the same files; CI checks both |
| B. Compose builds the image of the edge | One way | After `git pull`, `docker compose up -d` keeps the old image without `--build` |
| C. Compose names the published image of the edge | One way, nothing built | The image contains the manifest, so its digest cannot be in the same commit |
| D. A Caddyfile for hosts beside that of the laptop | Each is simple | The one for hosts is tested less and drifts away |
| E. `config/` in the image of the page | One image fewer changes | A changed level needs a release of the page, and the manifest belongs to the whole |

## Decision

Option A.

- One Caddyfile.  What a host changes is an environment variable whose default
  is the laptop's value.  `SITE_FORM=public` turns on what only the internet
  needs: HTTPS only, HSTS, closed routes.
- The edge serves `config/` itself, in both forms.
- The edge believes `X-Forwarded-For` only from `TRUSTED_PROXIES`, empty by
  default, reads it from the right and passes one address on.
- A public site that is not told about HTTPS redirects for ever.  It does not
  fall back to HTTP.
- HSTS starts with one day, because a browser cannot be told to forget it.
- The Content Security Policy allows no inline script except by its hash, and
  no inline style.
- The edge runs as an ordinary user and listens on 8080 and 8443.
- Restarting an unhealthy container is the job of the host.

## Consequences

- The open routes are no longer only those of the page: see
  [ADR 0007](0007-public-api.md).
- A page that calls a new API route, or has another inline script, needs a
  change of the Caddyfile together with its new commit.  CI notices both.
- Caddy's digest is in three files; `scripts/check_release.sh` compares them.
- The certificates of a machine without a proxy are in the volume
  `certificates` of `compose.https.yaml`.  The volume `caddy-data` of version
  0.1.0 is not used any more.
- No HTTP/3: Caddy would tell browsers the port inside the container.
- A host whose proxy does not send `X-Forwarded-Proto` needs a change here.

- The published image of the edge belongs to a version of the website and is
  not in its manifest (#30); the text of the release has its digest.

## Validation

- `scripts/check_hosted.sh` runs the images alone behind a second proxy: HTTPS,
  routes, clients with invented addresses, whole games in a browser.
- `scripts/check_site.sh` compares the policy with the page.
- CI starts `compose.https.yaml` with a local certificate authority.
