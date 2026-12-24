---
name: compose-release
description: Compose a release of the whole Gomoku product in gomoku-deploy - choose the version of each component, update the pins, the manifest and the changelog, and open the release PR. Use when Dominik asks to release the whole project or a pre-release of it. Not for the release of a single component.
---

# Compose release (role: Release manager)

> Source: `agents/skills/` in `dominik-skorka/gomoku-deploy`. `.agents/skills/` holds a generated copy; change the source and rebuild (see the AGENTS.md header).

Rules: AGENTS.md sections 1, 2, 4, 5, 6 and "Releases" and P2 of the Project part. The version of the product is the version of `gomoku-deploy`; `config/release.json` is its manifest.

## Kinds of release

| Kind | Version | Components |
|---|---|---|
| Full | `X.Y.Z` | Released only: each pinned commit is the commit of a component's tag `vX.Y.Z` without a suffix |
| Pre-release | `X.Y.Z-beta.N`, `X.Y.Z-rc.N` | Released, pre-released, or any commit of the component's default branch that passed its required checks |

## Preconditions (otherwise stop and report)

- `config/release.json` exists and `.github/workflows/ci.yml` on `main` has a job `release`. Otherwise the product cannot be published yet: give a preview: do steps 1, 2, 4 and 5, create nothing, and report the table, the version, what a player notices and what is missing.
- The local checkout is at the live `main`, whose latest commit passed all required checks.
- No other release PR is open here. If an open PR changes a pin, say so and agree the order with Dominik.
- The page has "About". Until it does, say in step 7 that this check was `NOT RUN`.

## Steps

"Last release" means the last full one (`vX.Y.Z` without a suffix), of a component or of the product. In the manifest a commit with a tag of its own, also of a pre-release, has that version and `commits_after` 0. Any other commit has the last release and the number of commits after it; without a release that is 0.0.0 and all commits of its history. If there is no release, show the changes since the commit pinned now.

1. For `gomoku`, `gomoku-rs` and `gomoku-web` read live: the pinned commit, the last release tag, a newer pre-release tag if there is one, the head of the default branch and its checks, and the commits between them.
2. Show Dominik one table: component, pinned now, last release, unreleased changes, proposal. For each component with unreleased changes propose one of: keep the last release, release it first, or, only in a pre-release of the product, take its pre-release or the development commit. Ask for the composition, unless the request already decides it.
3. For a component to release first, follow `prepare-release` and `publish-release` in its repository, then come back. One acceptance at a time.
4. Check that the components fit together: a new API field or setting that the page needs exists in both pinned servers; `config/config.json` uses only fields the pinned page knows and settings the pinned servers accept. If a new commit needs any other change here, such as in `tools/e2e/` or `config/config.json`, pin it first in a normal PR together with that change.
5. Propose the product version: the most significant change of any component, or of this repository, since the last release of the product. Rate the changes of a development commit by the table "Releases" in `AGENTS.md` of its repository. The first release has the version the Project part names. A further pre-release of the same version raises only N.
6. On a branch `chore/release-X.Y.Z` update:
   - `compose.yaml` and `compose.build.yaml`: the image digest and the commit of each changed component, in every place they are written;
   - `config/release.json`: version, date, and for each component its version, `commits_after`, revision and image digest. The digest is that of the image CI published for exactly this commit; if there is none, stop;
   - `CHANGELOG.md`: what a player notices first, then the component versions with links to their releases. Name each development component and link its comparison since the last release.
7. Run the checks of P3 on the images named by digest; do not test a local build instead. Open the site, play a game on an engine of each server and compare "About" with the manifest.
8. Open a Draft PR `chore(release): vX.Y.Z` with the table of step 2, the comparison link of every changed component, the evidence and known problems. Run `verify-change` and the independent review: this PR changes what runs.

## Output

- Report to Dominik in Polish: product version and kind, component table (old and new version), what a player notices, known problems, PR link and head SHA.
- One question: "Accept PR #N at <sha> and publish vX.Y.Z?"

## Stop

Stop at the choice of components if the request leaves it open, and at the acceptance of the PR. Never pin a commit that exists only on the branch of an open PR. Never call a release full if it contains a development component. A release is not a deployment.
