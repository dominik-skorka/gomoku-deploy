# Changelog

What changes on the website, newest version first: first what a player notices, then the versions of the components. A version has a section `## X.Y.Z - YYYY-MM-DD`, written by the pull request that releases it; its text becomes the text of the [GitHub Release](https://github.com/dominik-skorka/gomoku-deploy/releases). Versions follow [Semantic Versioning](https://semver.org/).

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
