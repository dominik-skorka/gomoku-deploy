---
name: compose-release
description: Compose a release of the whole Gomoku product in gomoku-deploy - choose the version of each component, update the pins, the manifest and the changelog, and open the release PR. Use when Dominik asks to release the whole project or a pre-release of it. Not for the release of a single component.
---

# Compose release (role: Release manager)

> Source: `agents/skills/` in `dominik-skorka/gomoku-deploy`. `.agents/skills/` holds a generated copy; change the source and rebuild (see the AGENTS.md header).

Rules: AGENTS.md sections 1, 2, 4, 5, 6 and "Releases" and P2 of the Project part. The version of the product is the version of `gomoku-deploy`; `config/release.json` is its manifest.

The image of the edge, `gomoku-edge`, belongs to the product and gets its version from CI; it needs no pin.

## Kinds of release

| Kind | Version | Components |
|---|---|---|
| Full | `X.Y.Z` | Released only: each pinned commit is the commit of a component's tag `vX.Y.Z` without a suffix |
| Pre-release | `X.Y.Z-beta.N`, `X.Y.Z-rc.N` | Released, pre-released, or any commit of the component's default branch that passed its required checks |

## Preconditions (otherwise stop and report)

- `config/release.json` exists and `.github/workflows/ci.yml` on `main` has a job `release`. Otherwise the product cannot be published yet: give a preview: do steps 1, 2, 4 and 5, create nothing, and report the table, the version, what a player notices and what is missing.
- The local checkout is at the live `main`, whose latest commit passed all required checks.
- No other release PR is open here. If an open PR changes a pin, say so and agree the order with Dominik.

## Steps

"Last release" means the last full one (`vX.Y.Z` without a suffix), of a component or of the product. In the manifest a commit with a tag of its own, also of a pre-release, has that version and `commits_after` 0. Any other commit has the last release and the number of commits after it; without a release that is 0.0.0 and all commits of its history. If there is no release, show the changes since the commit pinned now.

1. For `gomoku-rs` and `gomoku-web` read live: the pinned commit, the last release tag, a newer pre-release tag if there is one, the head of the default branch and its checks, and the commits between them.
2. Show Dominik one table: component, pinned now, last release, unreleased changes, proposal. For each component with unreleased changes propose one of: keep the last release, release it first, or, only in a pre-release of the product, take its pre-release or the development commit. Ask for the composition, unless the request already decides it.
3. For a component to release first, follow `prepare-release` and `publish-release` in its repository, then come back. One acceptance at a time.
4. Check that the components fit together: a new API field or setting that the page needs exists in the pinned server; `config/config.json` uses only fields the pinned page knows, and `config/levels-v1.json` settings the pinned server accepts. If a new commit needs any other change here, such as in `tools/e2e/` or `config/config.json`, pin it first in a normal PR together with that change.
5. Propose the product version: the most significant change of any component, or of this repository, since the last release of the product. Rate the changes of a development commit by the table "Releases" in `AGENTS.md` of its repository. The first release has the version the Project part names. A further pre-release of the same version raises only N.
6. On a branch `chore/release-X.Y.Z` update:
   - each changed component with `scripts/pin.sh COMPONENT COMMIT`, which writes `config/release.json`, `compose.yaml` and `compose.build.yaml`. If it finds no image of the commit, stop. Run it again for a component whose commit was released after it was pinned;
   - `config/release.json`: `version` and `date`;
   - `CHANGELOG.md`: what a player notices first, then the component versions with links to their releases. Name each development component and link its comparison since the last release;
   - `config/changelog.json`: a first entry with the same version and date, and in `changes` what a player notices, as short plain texts in English and Polish, the same changes in both. Take them from the player part of `CHANGELOG.md`, never more than it says. Remove the entry of an earlier pre-release of this version;
   - only for a full release, `config/test-report.json`: see step 7, and in the section of `CHANGELOG.md` a line of its own with the result and the link of the test report. `scripts/test_report.py` names the line it wants.
7. Only for a full release, fill in `config/test-report.json` for this version (rules: `docs/adr/0008-test-report.md`):
   - `manual`: one entry for each English text in `changes` of `config/changelog.json`, word for word; more entries for other changes. `result` is `passed` or `failed` with `who` and `date`, or `not tested` or `not needed` with a `reason`. Write `passed` only for what somebody said they tested; ask Dominik for what is missing, in one list of what to try;
   - the open issues with the label `bug` in the components and here: each is in `known_problems` (`issue`, `effect` for the player, `plan`, `p1`: true if the website must not be published with it, as the ADR defines; name each problem and your value to Dominik), or in `irrelevant` with the reason. Add known problems without that label;
   - `not_tested`: what nobody tested. Read the old list again instead of keeping it.
8. Run the checks of P3 on the images named by digest; do not test a local build instead. `scripts/check_play.sh` compares "About" with the manifest and plays on the server; open its screenshot `about.png` and check that it names the new versions of the page and of the server.
9. Open a Draft PR `chore(release): vX.Y.Z` with the table of step 2, the comparison link of every changed component, the evidence and known problems. The job `report` is not a required check, but on `main` nothing is published unless it passed at the last commit of the PR: wait for it, and after a rename of the PR rerun it. Every run on that commit counts: rerun a red one in its own run, do not close and reopen the PR. It shows the test report in the summary of its run: link it. Read it, and correct `config/test-report.json` or the line in `CHANGELOG.md` if it fails for them; never leave out a bug or a missing test to change the result. Run `verify-change` and the independent review: this PR changes what runs.

## Output

- Report to Dominik in Polish: product version and kind, component table (old and new version), what a player notices with the Polish and English texts of `config/changelog.json`, the result of the test report with its link and what was not tested by hand, known problems, PR link and head SHA.
- One question: "Accept PR #N at <sha> and publish vX.Y.Z?"

## Stop

Stop at the choice of components if the request leaves it open, and at the acceptance of the PR. Never pin a commit that exists only on the branch of an open PR. Never call a release full if it contains a development component. A release is not a deployment.
