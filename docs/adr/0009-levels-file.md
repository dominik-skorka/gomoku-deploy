# ADR 0009: One file with the difficulty levels, for every client

- Status: Accepted (by Dominik on 2026-12-31, with the plan of #94)
- Issue: [#94](https://github.com/dominik-skorka/gomoku-deploy/issues/94), part of
  [#92](https://github.com/dominik-skorka/gomoku-deploy/issues/92)

## Context

The levels were in `config.json`, beside the address of the server and settings
of the page.  That format belongs to the page and has no version.  Apps for
phones are to offer the same levels.  An app that read the file would break when
the page changed it; one with a copy of its own would keep old levels, such as
the Medium from before
[#99](https://github.com/dominik-skorka/gomoku-deploy/issues/99).

## Alternatives

| Option | Pros | Cons |
|---|---|---|
| A. A file of its own under `/config/` | Nothing new to serve; changed without a new server; compared and attached to a release like the other files | A client asks at two addresses, the file and the API |
| B. `GET /v1/levels` of the server | One address, in the OpenAPI document | Every changed level needs a new image of the server, and the API is no longer generic |
| C. `config.json` with a version | Least work | Apps depend on what only the page needs |

## Decision

Option A: `config/levels-v1.json`, public under `/config/levels-v1.json`, described
by `levels-v1.schema.json` beside it.

- `brain` and `overrides` are what `POST /v1/move` takes as `brain` and
  `brain_overrides`.  A level names no server.
- Version 1 only gets optional fields, and a client ignores those that it does
  not know.  Anything else is a new file, `levels-v2.json`, beside this one.  As
  for the API ([ADR 0007](0007-public-api.md)), this holds from the first
  published app on.
- A client asks for the file when it starts and has a copy built in, for the case
  that the file cannot be read.  The copy never comes first.
- A new value of `brain` or a new key in `overrides` stays in version 1.  A client
  with an engine of its own that does not take a level as it is asks the server for
  its moves, and does not offer it without a connection.  It never plays the level
  with changed settings.
- Clients have the names of the levels in each language, by `id`; `label` is for
  a level that they do not know.

## Consequences

- A changed level reaches every client without a new version of an app, but plays on
  the server where the engine in an app is too old for it.
- `config.json` keeps the server and `idleDefragSeconds`.  Levels in it are an error.
- A version without the file is not deployed by the scripts of `main`:
  `scripts/go_back.sh` does it.
- A level on a second server would need an optional field.

## Validation

- `tools/e2e/check_levels.mjs` compares the file with its schema (`ajv`, only for
  this check) and refuses unknown fields, because clients would ignore a slip.
- `scripts/check_release.sh`: no `id` twice, a known default level, no levels in
  `config.json`.
- `scripts/check_site.sh`: the site serves the file, and the server takes every level.
