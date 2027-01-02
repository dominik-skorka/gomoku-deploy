# Changelog

What changes on the website, newest version first: first what a player notices, then the versions of the components. A version has a section `## X.Y.Z - YYYY-MM-DD`, written by the pull request that releases it; its text becomes the text of the [GitHub Release](https://github.com/dominik-skorka/gomoku-deploy/releases). Versions follow [Semantic Versioning](https://semver.org/).

## 0.8.0 - 2027-01-02

Tic Tac Toe joins gomoku, "Master" is stronger, and the board has a second look. The website runs without the Python server, and its API has one public address, `/v1`.

Test report: [accepted with known problems](https://github.com/dominik-skorka/gomoku-deploy/releases/download/v0.8.0/test-report.md).

**Before an update:**

- A changed `config/config.json` does not work any more: its server was at `/api-rust`, which now answers 404. The new file has the server at `/`.
- Changed levels belong in the new file `config/levels-v1.json`, without `api`. Levels in `config.json` have no effect.
- A clone is updated in place with `git fetch --tags`, `git checkout v0.8.0` and `docker compose up -d --remove-orphans --force-recreate`. If `config/config.json` was changed, `git checkout` refuses; `git stash` before it puts the change aside. The last command stops the Python server of the old version and starts the proxy again with its new routes; without that no game against the computer works.
- A page that is open during the update has to be reloaded. A running game is kept only if it was saved before.

For players:

- Tic Tac Toe on a 3x3 board, chosen with a switch above the board: for two people or against the computer, at the levels "Easy", "Medium" and "Hard". "Hard" never loses. Each of the two games is kept while the page is open. Hint, undo, resign, saving and loading work as in gomoku.
- "Master" is stronger than "Hard": it plays with the same engine and looks up to 10 moves ahead, "Hard" up to 6. In 400 measured games it won 247 and lost 147 ([docs/LEVELS.md](https://github.com/dominik-skorka/gomoku-deploy/blob/v0.8.0/docs/LEVELS.md)). About every fifth of its moves takes 5 to 10 seconds. A "Master" changed in the browser keeps its settings. "Easy", "Medium" and "Hard" play as before.
- A second look of the board, a grid with X and O. The button for the theme now opens the menu "Appearance", with the theme and the look of the board. The wooden board stays the default; Tic Tac Toe always has the grid.
- "New game" says in words how a level plays, such as "plans attacks", instead of its typical time for a move. A level changed in the browser is marked "edited here", and an added level shows its engine.
- The window with the result no longer says "Five in a row" after a win.
- In Safari on an iPhone the board no longer changes its size on scrolling.
- The language menu shows flags.
- "About" says only "Server", without the name of the only server.
- "Export" in "Difficulty levels" saves the file `levels-v1.json` instead of `config.json`.
- The page uses a new version of the game server's API. Saved games and levels changed in the browser work as before.

For those who run the site:

- The Python server is gone, with its image, its plug-ins and the variables `GOMOKU_LOGFIRE_SEND`, `LOGFIRE_TOKEN`, `GOMOKU_CONTEXT`, `GOMOKU_REVISION`, `GOMOKU_PLUGINS` and `GOMOKU_PLUGINS_DIR`. A host that runs images only no longer needs `API_HOST` and `API_PORT` for the edge. Its engines are still in [gomoku](https://github.com/dominik-skorka/gomoku).
- "Master" uses one processor core, before up to four, but for up to 10 seconds a move. On a slower host its lead over "Hard" is smaller.
- A search of the server stops when the browser closes the connection, for example when a new game starts. One client address, which several players may share, gets at most half of the places for searches at once, but at least one; `max_searches_per_client` in the settings of the server changes that ([gomoku-rs 0.4.0](https://github.com/dominik-skorka/gomoku-rs/releases/tag/v0.4.0)).
- The API is at `/v1` and `/versions`. Everything under `/api/` and `/api-rust/` answers 404, so the interactive documentation at `/api/docs` is gone too. Errors have a new form ([gomoku-rs 0.3.0](https://github.com/dominik-skorka/gomoku-rs/releases/tag/v0.3.0)). The public form also opens `GET /versions` and the OpenAPI document `GET /v1/openapi.json` ([ADR 0007](https://github.com/dominik-skorka/gomoku-deploy/blob/v0.8.0/docs/adr/0007-public-api.md)). `POST /v1/move` takes `win_length`, boards start at 3x3, and `GET /v1/brains` also lists the engine `tictactoe`. Until the first official release the API may still change.
- The difficulty levels of gomoku are in a file of their own, for the page and for later apps ([ADR 0009](https://github.com/dominik-skorka/gomoku-deploy/blob/v0.8.0/docs/adr/0009-levels-file.md)). The page no longer shows their `typicalSeconds`. The levels of Tic Tac Toe are not in the file and cannot be changed.
- `scripts/deploy.sh` refuses to go back to the versions 0.2.0 to 0.7.0; `scripts/go_back.sh HOST VERSION` does it ([docs/DEPLOYMENT.md](https://github.com/dominik-skorka/gomoku-deploy/blob/v0.8.0/docs/DEPLOYMENT.md#go-back)). The script of a host has a new command, `stop SERVICE`.
- A full release has a test report, `test-report.md`, and the result of every test, `test-results.zip` ([ADR 0008](https://github.com/dominik-skorka/gomoku-deploy/blob/v0.8.0/docs/adr/0008-test-report.md)).
- Still open, as in 0.7.0: if Caddy itself ends TLS (`compose.https.yaml`), a crafted server name in a TLS handshake can cost it several seconds of computing time ([GO-2026-7051](https://pkg.go.dev/vuln/GO-2026-7051)). A site behind a proxy that ends TLS is not affected.
- The library `regexp2` in the same Caddy has a published fault as well ([GHSA-v7h7-2qgc-qrhh](https://github.com/advisories/GHSA-v7h7-2qgc-qrhh)). The site does not use the function that needs it.

| Component | Version |
|---|---|
| Page | [gomoku-web 0.7.0](https://github.com/dominik-skorka/gomoku-web/releases/tag/v0.7.0) |
| Server | [gomoku-rs 0.4.0](https://github.com/dominik-skorka/gomoku-rs/releases/tag/v0.4.0) |

To start it (needs Docker with Compose, on `linux/amd64`):

```bash
git clone --branch v0.8.0 https://github.com/dominik-skorka/gomoku-deploy.git gomoku-0.8.0
cd gomoku-0.8.0
docker compose up -d --remove-orphans
```

The site is then at <http://localhost:8080>.

## 0.7.0 - 2026-12-31

"Medium" is easier. In Chrome and Edge you choose where a game is saved.

**Before you update:**

- If you changed `config/config.json` and want the easier "Medium", make your changes in the new file. With the old one "Medium" plays as in 0.6.0, although its hint says "one move ahead".

For players:

- "Medium" is easier: it looks one move ahead instead of two and considers fewer moves. "Easy", "Hard" and "Master" play as before. A "Medium" that you changed in this browser stays as you set it.
- "Save game" asks for the folder and the name of the file, and "Load game" opens in the folder that was used last. This works in Chrome and Edge, over HTTPS or on localhost. Elsewhere, as in Safari and Firefox, the game is downloaded as before.
- Buttons and options under the mouse are highlighted, also in windows such as "New game".
- With the theme "System" on a dark device the stopped clock, the error texts and the red buttons under the mouse have the right colours.

For those who run the site:

- A snapshot version with the newest state of all components can be published for tests at any hour, as a pre-release like the nightly versions ([README](https://github.com/dominik-skorka/gomoku-deploy/blob/v0.7.0/README.md#try-the-newest-changes)). It is not meant for a public site.
- `scripts/measure_levels.sh` measures how far apart the levels in `config/config.json` are, if all play on the Rust server ([docs/LEVELS.md](https://github.com/dominik-skorka/gomoku-deploy/blob/v0.7.0/docs/LEVELS.md)). In these measurements "Master" was not measurably stronger than "Hard".
- Still open, as in 0.6.0: if Caddy itself ends TLS (`compose.https.yaml`), a crafted server name in a TLS handshake can cost it several seconds of computing time ([GO-2026-7051](https://pkg.go.dev/vuln/GO-2026-7051)). A site behind a proxy that ends TLS is not affected.
- The library `regexp2` in the same Caddy has a published fault as well ([GHSA-v7h7-2qgc-qrhh](https://github.com/advisories/GHSA-v7h7-2qgc-qrhh)). The site does not use the function that needs it.

| Component | Version |
|---|---|
| Page | [gomoku-web 0.5.0](https://github.com/dominik-skorka/gomoku-web/releases/tag/v0.5.0) |
| Python server | [gomoku 0.7.1](https://github.com/dominik-skorka/gomoku/releases/tag/v0.7.1) |
| Rust server | [gomoku-rs 0.2.1](https://github.com/dominik-skorka/gomoku-rs/releases/tag/v0.2.1) |

To start it (needs Docker with Compose, on `linux/amd64`):

```bash
git clone --branch v0.7.0 https://github.com/dominik-skorka/gomoku-deploy.git gomoku-0.7.0
cd gomoku-0.7.0
docker compose up -d
```

Then open <http://localhost:8080>.

## 0.6.0 - 2026-12-31

The page shows the result of a game in a window, has a choice of language, and offers only the engines of the Rust server. The four levels play as before.

**Before you update:**

- If you changed `config/config.json`, make your changes in the new file. The old one would offer the Python engines again and turn the defragmentation of the start screen on.
- If a level of yours in that file has `"api": "python"`, also add the Python server to `apis` (see below). Without it the page ignores the whole file and uses its built-in settings.

For players:

- At the end of a game a window says who won and how, and who played whom. "Rematch" starts the same game with the colours swapped.
- A menu with a globe at the top changes the language: English or Polish, or as in the browser. A game in progress goes on. Without a choice the page takes the first language of the browser that it has, so a browser with German, then Polish, now gets Polish.
- The page no longer offers the Python engines. A level of your own that plays on the Python server is hidden, not deleted. A built-in level that you moved to it plays as built in.
- The start screen no longer turns into a disk being defragmented when it is left idle.
- On the home screen of an iPhone the page has the Gomoku icon. If you added it before, remove it and add it again.

For those who run the site:

- The defragmentation is off by default. `DEFRAG_ENABLED=true` turns it on after 30 s, `DEFRAG_IDLE_SECONDS=N` after N seconds ([README](https://github.com/dominik-skorka/gomoku-deploy/blob/v0.6.0/README.md#configuration)).
- The Python server still runs and answers under `/api`. The page does not use it and "About" does not name it. To offer its engines again, add `{ "id": "python", "label": "Python", "base": "/api" }` to `apis` in `config/config.json`.
- Still open, as in 0.5.0: if Caddy itself ends TLS (`compose.https.yaml`), a crafted server name in a TLS handshake can cost it several seconds of computing time ([GO-2026-7051](https://pkg.go.dev/vuln/GO-2026-7051)). A site behind a proxy that ends TLS is not affected.
- The library `regexp2` in the same Caddy has a published fault as well ([GHSA-v7h7-2qgc-qrhh](https://github.com/advisories/GHSA-v7h7-2qgc-qrhh)). The site does not use the function that needs it.

| Component | Version |
|---|---|
| Page | [gomoku-web 0.4.0](https://github.com/dominik-skorka/gomoku-web/releases/tag/v0.4.0) |
| Python server | [gomoku 0.7.1](https://github.com/dominik-skorka/gomoku/releases/tag/v0.7.1) |
| Rust server | [gomoku-rs 0.2.1](https://github.com/dominik-skorka/gomoku-rs/releases/tag/v0.2.1) |

To start it (needs Docker with Compose, on `linux/amd64`):

```bash
git clone --branch v0.6.0 https://github.com/dominik-skorka/gomoku-deploy.git gomoku-0.6.0
cd gomoku-0.6.0
docker compose up -d
```

Then open <http://localhost:8080>.

## 0.5.0 - 2026-12-30

A new version of the page. The levels and the way the engines play did not change.

For players:

- "About" has a second tab, "Changelog", with the changes of each version.
- Before the first game a click or tap on the board opens "New game".
- In "Difficulty levels" the parameters of the engine are folded into "Advanced", which also counts the changed ones.
- "Report a problem" opens a window of its own, and the footer shows the version of the website again, now with a link to its release.
- The bar of a computer player shows "Computer" and the level, or only the level where there is no room for both. The algorithm and the server are in "Difficulty levels".
- In Safari no second frame is drawn around an option when "New game" or "Resign the game?" opens. Enter no longer resigns the game right after the question opens.

For those who run the site:

- On evenings on which something changed, a nightly version with the newest state of all components is published for tests, as a pre-release that is deleted after about 7 days. One YAML file starts it with Docker alone ([README](https://github.com/dominik-skorka/gomoku-deploy/blob/v0.5.0/README.md#try-the-newest-changes)). It is not meant for a public site.
- The texts of the tab "Changelog" come from `config/changelog.json`.
- Still open, as in 0.4.0: if Caddy itself ends TLS (`compose.https.yaml`), a crafted server name in a TLS handshake can cost it several seconds of computing time ([GO-2026-7051](https://pkg.go.dev/vuln/GO-2026-7051)). There is no Caddy image with the fix yet. A site behind a proxy that ends TLS is not affected.
- The library `regexp2` in the same Caddy has a published fault as well ([GHSA-v7h7-2qgc-qrhh](https://github.com/advisories/GHSA-v7h7-2qgc-qrhh)). The site does not use the function that needs it.

| Component | Version |
|---|---|
| Page | [gomoku-web 0.3.0](https://github.com/dominik-skorka/gomoku-web/releases/tag/v0.3.0) |
| Python server | [gomoku 0.7.1](https://github.com/dominik-skorka/gomoku/releases/tag/v0.7.1) |
| Rust server | [gomoku-rs 0.2.1](https://github.com/dominik-skorka/gomoku-rs/releases/tag/v0.2.1) |

To start it (needs Docker with Compose, on `linux/amd64`):

```bash
git clone --branch v0.5.0 https://github.com/dominik-skorka/gomoku-deploy.git gomoku-0.5.0
cd gomoku-0.5.0
docker compose up -d
```

Then open <http://localhost:8080>.

## 0.4.0 - 2026-12-28

The four levels of the website now play on the Rust server. "hard" and "master" search deeper than in 0.3.0.

**Before you update:**

- If you changed `config/config.json`, do not copy the old file over the new one: its levels would play on the Python server as before. Make your changes in the new file.
- If you run more than one replica, scale `api-rust` now; it is the server of the levels: `docker compose up -d --scale api-rust=3`.
- Settings of the Python server no longer reach the levels: a `gomoku.toml` of your own that you mounted into `api`, and the traces for Logfire, which the Rust server does not send. For the Rust server mount a file over `/etc/gomoku/gomoku.toml` in `api-rust`, starting from [its own](https://github.com/dominik-skorka/gomoku-rs/blob/v0.2.1/gomoku.toml), because some settings differ.

For players:

- "easy", "medium", "hard" and "master" play on the Rust server, which answers faster at the same depth. The difference is largest where the site has little computing time. "hard" now looks 6 moves ahead instead of 4, and "master" searches more too, so on a slow host these two can still take several seconds for a move.
- The Python engines are still there: choose them in the level settings. A level that you changed or added in this browser before the update keeps its server: the Python one, unless you chose the Rust one. To move it, choose the Rust server, or restore a changed level.

For those who run the site:

- The levels need the Rust server. Without the Python server the site works, only without its engines; in 0.3.0 it was the other way round. The proxy waits for the Rust server to be healthy when the site starts.
- `DEFRAG_ENABLED=false` turns off the disk defragmentation that the start screen shows when nobody touches it, and `DEFRAG_IDLE_SECONDS` sets after how many seconds it starts. A host that runs images only can now change this too. Without them `config/config.json` counts, as before ([README](https://github.com/dominik-skorka/gomoku-deploy/blob/v0.4.0/README.md#configuration)).
- One move of "master" can use up to four processor cores for a part of its time. If several people play at once, set `"overrides": { "probe_threads": 1 }` for this level in `config/config.json`.
- The Rust server has a fixed version of the library `smallvec`, which had a security advisory of medium severity. The server does not use the faulty part.
- The check for known vulnerabilities also covers OpenSSL and SQLite inside the Python of the image. It lists five open entries for SQLite, two of them of high severity, without a repaired release. The Python server does not use SQLite.
- Still open, as in 0.3.0: if Caddy itself ends TLS (`compose.https.yaml`), a crafted server name in a TLS handshake can cost it several seconds of computing time ([GO-2026-7051](https://pkg.go.dev/vuln/GO-2026-7051)). There is no Caddy image with the fix yet. A site behind a proxy that ends TLS is not affected.

| Component | Version |
|---|---|
| Page | [gomoku-web 0.2.0](https://github.com/dominik-skorka/gomoku-web/releases/tag/v0.2.0) |
| Python server | [gomoku 0.7.1](https://github.com/dominik-skorka/gomoku/releases/tag/v0.7.1) |
| Rust server | [gomoku-rs 0.2.1](https://github.com/dominik-skorka/gomoku-rs/releases/tag/v0.2.1) |

To start it (needs Docker with Compose, on `linux/amd64`):

```bash
git clone --branch v0.4.0 https://github.com/dominik-skorka/gomoku-deploy.git gomoku-0.4.0
cd gomoku-0.4.0
docker compose up -d
```

Then open <http://localhost:8080>.

## 0.3.0 - 2026-12-26

Update if you run 0.2.0: the Python server had known vulnerabilities in the packages that it uses. The levels and the way the engines play did not change.

For players:

- "Report a problem" in the footer opens "About" at a button to a form on GitHub. The versions of the website and your browser are already filled in, and the page itself sends nothing. Reports are public and need a GitHub account.
- The footer and "About" name the author, with a link to the LinkedIn profile. The version is no longer in the footer; it is in "About".

For those who run the site:

- The Python server has fixed versions of its packages, and Python 3.14.11. One of the faults let a crafted upload to `/v1/analyze` keep the server busy for over a second. The public form of the site does not open that route; the default form on your own computer does.
- A vulnerability can be reported [privately](https://github.com/dominik-skorka/gomoku-deploy/blob/v0.3.0/SECURITY.md).
- If Caddy itself ends TLS (`compose.https.yaml`), a crafted server name in a TLS handshake can still cost it several seconds of computing time ([GO-2026-7051](https://pkg.go.dev/vuln/GO-2026-7051)). There is no Caddy image with the fix yet. 0.2.0 has the same fault; a site behind a proxy that ends TLS is not affected.
- The check for known vulnerabilities runs every day instead of every week. It also reads what the authors of the packages publish themselves, and covers Python in the image and the crates of the Rust server. In those it names faults of `rustix` and `smallvec`, as in 0.2.0; the fixes need a new version of gomoku-rs.
- "Report a problem" and the author lead to the original project, also on a site of your own.

| Component | Version |
|---|---|
| Page | [gomoku-web 0.2.0](https://github.com/dominik-skorka/gomoku-web/releases/tag/v0.2.0) |
| Python server | [gomoku 0.7.1](https://github.com/dominik-skorka/gomoku/releases/tag/v0.7.1) |
| Rust server | [gomoku-rs 0.2.0](https://github.com/dominik-skorka/gomoku-rs/releases/tag/v0.2.0) |

To start it (needs Docker with Compose, on `linux/amd64`):

```bash
git clone --branch v0.3.0 https://github.com/dominik-skorka/gomoku-deploy.git gomoku-0.3.0
cd gomoku-0.3.0
docker compose up -d
```

Then open <http://localhost:8080>.

## 0.2.0 - 2026-12-25

The first full release that can be brought to a host on the internet. Since 0.2.0-beta.1 only the version numbers of the components changed.

**Before you update:**

- If you have a file `.env`, copy it to the new directory and look at `SITE_ADDRESS` in it. Remove the line `SITE_ADDRESS=:80`: the proxy now listens on port 8080 inside its container, and with the old line the site does not answer. If it names a domain, start the site with `compose.https.yaml` ([README](https://github.com/dominik-skorka/gomoku-deploy/blob/v0.2.0/README.md#on-the-internet)).
- If you changed `config/config.json`, copy it to the new directory too.
- The proxy no longer runs as root. If your `umask` is strict, such as 077, run `chmod -R a+rX deploy config` in the new directory.

For players:

- The first move of the Python engines after a start is as quick as later ones. Before, a new server could need up to 10 seconds for it on many computers.
- Every engine ends its move near its time limit, which is at most 10 seconds unless the site sets another. `minimax` and `negamax` have a time limit of their own in the level settings; before, they could think far longer. A level of your own that uses one of them with a large depth may therefore play weaker moves.
- When many players ask at once, each server works on a limited number of moves and lets the others wait. If a player waits too long, the page shows "Too many requests" and asks again by itself after a few seconds.
- A dialog, such as "About" or the level settings, stays open when it is closed and opened again quickly.

For those who run the site:

- It can run on a host from four images alone, without files of this repository and without the Docker socket, or on one machine with Compose and a certificate of its own. In this public form HTTP redirects to HTTPS, and only the API routes that the page uses are open ([README](https://github.com/dominik-skorka/gomoku-deploy/blob/v0.2.0/README.md#on-the-internet)).
- One command or workflow brings a published version to a host, or goes back to an older one, from 0.2.0-beta.1 on ([runbook](https://github.com/dominik-skorka/gomoku-deploy/blob/v0.2.0/docs/DEPLOYMENT.md)). Each host needs a small script; so far there is only `runner`, a rehearsal on the machine that runs it.
- The page has a Content Security Policy. None of the four images runs as root. A weekly check looks for known vulnerabilities in the images and packages.

| Component | Version |
|---|---|
| Page | [gomoku-web 0.1.1](https://github.com/dominik-skorka/gomoku-web/releases/tag/v0.1.1) |
| Python server | [gomoku 0.7.0](https://github.com/dominik-skorka/gomoku/releases/tag/v0.7.0) |
| Rust server | [gomoku-rs 0.2.0](https://github.com/dominik-skorka/gomoku-rs/releases/tag/v0.2.0) |

To start it (needs Docker with Compose, on `linux/amd64`):

```bash
git clone --branch v0.2.0 https://github.com/dominik-skorka/gomoku-deploy.git gomoku-0.2.0
cd gomoku-0.2.0
docker compose up -d
```

Then open <http://localhost:8080>.

## 0.2.0-beta.1 - 2026-12-25

For trying out 0.2.0: the first version that can be brought to a host on the internet.

**Before you update:**

- Look at `SITE_ADDRESS` in the file `.env`. Remove the line `SITE_ADDRESS=:80`: the proxy now listens on port 8080 inside its container, and with the old line the site does not answer. If it names a domain, start the site with `compose.https.yaml` ([README](https://github.com/dominik-skorka/gomoku-deploy/blob/v0.2.0-beta.1/README.md#on-the-internet)).
- The proxy no longer runs as root. If your `umask` is strict, such as 077, run `chmod -R a+rX deploy config` in the new directory.

For players:

- The first move of the Python engines after a start is as quick as later ones. Before, a new server could need about 10 seconds for it on many computers.
- Every engine ends its move near its time limit, which is at most 10 seconds unless the site sets another. `minimax` and `negamax` have a time limit of their own in the level settings; before, they could think far longer. A level of your own that uses one of them with a large depth may therefore play weaker moves.
- When many players ask at once, each server works on a limited number of moves and lets the others wait. If a player waits too long, the page shows "Too many requests" and asks again by itself after a few seconds.
- A dialog, such as "About" or the level settings, stays open when it is closed and opened again quickly.

For those who run the site:

- It can run on a host from four images alone, without files of this repository and without the Docker socket, or on one machine with Compose and a certificate of its own. In this public form HTTP redirects to HTTPS, and only the API routes that the page uses are open ([README](https://github.com/dominik-skorka/gomoku-deploy/blob/v0.2.0-beta.1/README.md#on-the-internet)).
- One command or workflow brings a published version to a host, or goes back to an older one, from this version on ([runbook](https://github.com/dominik-skorka/gomoku-deploy/blob/v0.2.0-beta.1/docs/DEPLOYMENT.md)). Each host needs a small script; so far there is only `runner`, a rehearsal on the machine that runs it.
- The page has a Content Security Policy. None of the four images runs as root. A weekly check looks for known vulnerabilities in the images and packages.

This version uses development commits of the components:

| Component | Commit | Changes |
|---|---|---|
| Page | [gomoku-web b235dad97a13](https://github.com/dominik-skorka/gomoku-web/commit/b235dad97a1328aba9ed424f9664372e4222faf2) | [since 0.1.0](https://github.com/dominik-skorka/gomoku-web/compare/v0.1.0...b235dad97a1328aba9ed424f9664372e4222faf2) |
| Python server | [gomoku 1918da8836d8](https://github.com/dominik-skorka/gomoku/commit/1918da8836d86571b98aca7cee8ddce7f9f538d2) | [since 0.6.0](https://github.com/dominik-skorka/gomoku/compare/v0.6.0...1918da8836d86571b98aca7cee8ddce7f9f538d2) |
| Rust server | [gomoku-rs c3a9103d323a](https://github.com/dominik-skorka/gomoku-rs/commit/c3a9103d323a705ab6243c28326d6376ee2ddf2a) | [since 0.1.0](https://github.com/dominik-skorka/gomoku-rs/compare/v0.1.0...c3a9103d323a705ab6243c28326d6376ee2ddf2a) |

To start it (needs Docker with Compose, on `linux/amd64`):

```bash
git clone --branch v0.2.0-beta.1 https://github.com/dominik-skorka/gomoku-deploy.git gomoku-0.2.0-beta.1
cd gomoku-0.2.0-beta.1
docker compose up -d
```

Then open <http://localhost:8080>.

## 0.1.0 - 2026-12-24

The first full release of the website: every component is a released version. A player notices no difference from 0.1.0-beta.1, except for the version numbers.

- Gomoku in the browser, on a phone, tablet or computer, in English and Polish. Each side is a human or the computer.
- Four levels, Easy, Medium, Hard and Master, and levels of your own, with the settings that the servers offer. The engines run on two servers, one in Python and one in Rust.
- Games can be saved, loaded, replayed and played on.
- "About", behind the version in the footer, shows which version of each component is running.

| Component | Version |
|---|---|
| Page | [gomoku-web 0.1.0](https://github.com/dominik-skorka/gomoku-web/releases/tag/v0.1.0) |
| Python server | [gomoku 0.6.0](https://github.com/dominik-skorka/gomoku/releases/tag/v0.6.0) |
| Rust server | [gomoku-rs 0.1.0](https://github.com/dominik-skorka/gomoku-rs/releases/tag/v0.1.0) |

To start it (needs Docker with Compose, on `linux/amd64`):

```bash
git clone --branch v0.1.0 https://github.com/dominik-skorka/gomoku-deploy.git gomoku-0.1.0
cd gomoku-0.1.0
docker compose up -d
```

Then open <http://localhost:8080>.

## 0.1.0-beta.1 - 2026-12-24

The first version of the website, for trying out releases before 0.1.0.

- Gomoku in the browser, on a phone, tablet or computer, in English and Polish. Each side is a human or the computer.
- Four levels, Easy, Medium, Hard and Master, and levels of your own, with the settings that the servers offer. The engines run on two servers, one in Python and one in Rust.
- Games can be saved, loaded, replayed and played on.
- "About", behind the version in the footer, shows which version of each component is running.

No component has a release of its own yet, so this version uses development commits:

| Component | Commit |
|---|---|
| Page | [gomoku-web fc6ba26846c6](https://github.com/dominik-skorka/gomoku-web/commit/fc6ba26846c6357edbf314ca380b950786978909) |
| Python server | [gomoku 19684820ca46](https://github.com/dominik-skorka/gomoku/commit/19684820ca4651aa862a8c75e9f68dd021d56ee7) |
| Rust server | [gomoku-rs c74eb3010e05](https://github.com/dominik-skorka/gomoku-rs/commit/c74eb3010e058104eae467a119f53e1eba9edf0c) |

To start it (needs Docker with Compose, on `linux/amd64`):

```bash
git clone --branch v0.1.0-beta.1 https://github.com/dominik-skorka/gomoku-deploy.git gomoku-0.1.0-beta.1
cd gomoku-0.1.0-beta.1
docker compose up -d
```

Then open <http://localhost:8080>.
