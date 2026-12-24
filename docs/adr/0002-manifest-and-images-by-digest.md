# ADR 0002: A manifest and images by digest

- Status: Accepted (by Dominik on 2026-12-24, with the plan of #15)
- Issue: [#15](https://github.com/dominik-skorka/gomoku-deploy/issues/15), part of
  [#3](https://github.com/dominik-skorka/gomoku-deploy/issues/3)

## Context

The website is made of three components with versions of their own.  It had no
version itself, and Compose built the components from their commits.  Two builds
of one commit differ, because base images and system packages move, so a commit
did not say what had been running.  A version of the website has to be startable
again, identical, from its number.

Since #12 the CI of each component publishes the image of every commit of its
default branch, exactly the one it checked, and never replaces it.

## Alternatives

| Option | Pros | Cons |
|---|---|---|
| A. The digests are written in `compose.yaml` and in a manifest; a script writes both, CI compares them | `docker compose up -d` in a clone is enough; the manifest is plain data for the page and for tools | The same value in several files |
| B. Compose reads variables from a file generated from the manifest | One place | Without the generating step nothing starts, or something else does |
| C. Only commits; a script looks up the images | Short manifest | Needs the script, and the answer of the registry decides what runs |
| D. Keep building from source | No registry | Never the same image twice |

## Decision

Option A.

- `config/release.json` is the manifest.  The tag of this repository gives the
  version of the website, so a version leads to its manifest and the manifest
  to the images.
- `compose.yaml` names every image by digest, also those of other projects.
- `compose.build.yaml` keeps the build from source, for local checkouts,
  plug-ins, and the day the registry is gone.  Its images have other names.
- Only a pre-release may contain a component that is not released.

## Consequences

- A component reaches the website only from a commit that has an image, so
  after its CI has passed.
- Starting the site for the first time needs GHCR and Docker Hub.  The images
  are for `linux/amd64`.
- An image that a release names must never be deleted.  Without it only the
  build from source is left, which gives the same code but not the same image.
- Fixes of Caddy, also security fixes, arrive only with a new digest here.
- `docker compose up --build` alone builds nothing any more.

## Validation

- `scripts/check_release.sh` compares the files, the components and the
  registry; `scripts/test_release.sh` shows that it rejects wrong ones.
- CI starts the published images (`site`) and a build from source (`source`)
  and checks both with `scripts/check_site.sh`.
