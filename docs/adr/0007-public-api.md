# ADR 0007: The public API for the page and for apps

- Status: Accepted (by Dominik on 2026-12-31, with the plan of #93)
- Issue: [#93](https://github.com/dominik-skorka/gomoku-deploy/issues/93), part of
  [#92](https://github.com/dominik-skorka/gomoku-deploy/issues/92)
- Changed on 2027-01-01: `v1` is fixed from the first official release too, not
  only from the first app
  ([#122](https://github.com/dominik-skorka/gomoku-deploy/issues/122))

## Context

Apps for phones are planned.  A page is replaced with its server; an installed
app is not, and it may be used for years.  Up to version 0.7.0 the API was under
`/api-rust`, a name of the implementation, while the server's own document
said `/v1`.  On the internet neither that document nor the list of versions
could be read, and no rule said how the API may change.

## Alternatives

| Option for the path | Pros | Cons |
|---|---|---|
| A. `/v1` on every address | The same path in the document, in tests and in public; works with and without a domain of its own | The page may never use the paths `/v1` and `/versions` itself |
| B. `/api/v1` | Clear separation from the page | On a domain such as `api.example.com` the prefix says nothing, and the document names other paths |
| C. Only a domain of its own | Independent of the page | Needs the domain now, and CORS for the page |

## Decision

Option A.  The edge passes `/versions` and every `/v<number>` to the server
unchanged, on each address that leads to it.  The page uses the same routes as
the apps.  In the public form these are open, and everything else of the API
answers 404:

| Request | For |
|---|---|
| `POST /v1/move` | A move |
| `GET /v1/brains` | The engines |
| `GET`, `POST /v1/brains/{name}/settings` | The settings of an engine, and their check |
| `GET /versions`, `GET /v1/openapi.json` | The versions and the contract |

`POST /v1/evaluate` and `GET /v1` are in the document but stay closed: no client
uses them, and a route is easier to open later than to close.

Rules for the versions:

- `v1` may change until the first official release of the website or the first
  published app, whichever comes first.  From then on it only gets additions;
  anything else needs `v2` beside it.
- Servers are updated before clients.
- A deprecated version is served for at least 12 more months.
- A client treats an error `code` that it does not know by the status, and
  copes with errors without a `code`: a 404, 502 or 504 may come from a proxy.

## Consequences

- A domain for the API needs no change here.
- A client that asks for a closed route gets a 404 without a `code`, also for
  `/v2`.  On a laptop the server answers that one, with `unsupported_version`.
- A new public route needs a change of the Caddyfile and of this list.
- Before that release or app, whichever comes first, notices of deprecation and
  a check against breaking changes have to exist.
- There is no key: whatever is in an app can be read from it.  The limit per
  address protects the server.

## Validation

- `scripts/check_public.sh` tries the open routes and many closed ones, also
  with another case, encoding and `..`.
- `scripts/check_site.sh` compares the paths that the server names with those of
  the site.
- `scripts/check_contract.sh` compares the server with the page.
- `tools/clients/check.sh kotlin|swift URL` of gomoku-rs generates a client from
  the document and plays a move on a running site.
