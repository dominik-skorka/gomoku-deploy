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
- For a full release: Dominik said that he has time to test it. An open issue in its milestone does not stop it.
- No other release PR is open here. If an open PR changes a pin, say so and agree the order with Dominik.

## Order of a full release

One version is open at a time. Everything that is accepted is merged at once, here and in the components, and belongs to it; its number stands in the one open milestone. It is composed when Dominik says that he has time to test. What is not merged then moves to the next version. So nothing waits while he has no time, and every merge may be released next: merge a part of an unfinished feature only if a player does not notice it or it is useful as it is.

1. **Candidate.** Name the newest nightly version, or a snapshot if something that runs has changed since; his word that he has time is the consent to that snapshot. Note the commit of this repository (the parent of its tag) and of each component (its `release.json`). Both kinds have passed all checks of the whole.
2. **Freeze.** It begins when he starts to test. Tell the threads with open PRs: until it ends, merge only fixes for this version, and here also documentation and skills. Nothing but fixes goes into the components, so that their release PRs keep their heads. It ends when the version is published, when he stops, or at the end of that day, whichever comes first; tell the same threads. Only if the release PR of the whole is merged by then, it lasts here until the publication.
3. **Test.** Give him the file of the candidate and one list of what to try (step 7): each change that players notice, and what nobody has tested yet.
4. **Comparison.** Published is only what he tested. Compare the default branch of a component with its commit in the candidate, before its release PR and again just before the merge. Do the same for the whole: `main` with the noted commit, and both released components with their commits in the candidate. Only documentation, CI, tests and the changes of the release PRs themselves may differ. If anything else does, a fix too, show it to Dominik: he tests it in a new candidate, or the report says `not tested` for it.
5. **Publication.** Release each component that has changes (step 3), then compose the whole from these releases (steps 5 to 9). The code is what he tested, apart from what the report names as `not tested`; the images of the components are built again with the version number, and CI checks them.

If he stops halfway, nothing is published and nothing has to be undone. End the freeze and keep his results with the commits of the candidate. Next time take a new candidate; its list has what he has not tested and what has changed since. If the components were released already, they stay released, and only the whole waits.

If the test finds a fault, Dominik chooses:

- Fix it, or revert the change that has it, on the default branch, in an issue and a PR of its own. Ask with the acceptance of that PR whether to publish a snapshot as the new candidate. Compare the new candidate with the one on which he got each result: he tests the fix, what it touches and everything else that has changed since; his other results stay.
- Publish with it as a known problem. This is possible only if it is not P1 and no entry in `manual` is `failed` (step 7): the report rejects both. Never write another result to make it possible.

## Steps

"Last release" means the last full one (`vX.Y.Z` without a suffix), of a component or of the product. In the manifest a commit with a tag of its own, also of a pre-release, has that version and `commits_after` 0. Any other commit has the last release and the number of commits after it; without a release that is 0.0.0 and all commits of its history. If there is no release, show the changes since the commit pinned now.

1. For `gomoku-rs` and `gomoku-web` read live: the pinned commit, the last release tag, a newer pre-release tag if there is one, the head of the default branch and its checks, and the commits between them.
2. Show Dominik one table: component, pinned now, last release, unreleased changes, proposal. For each component with unreleased changes propose one of: keep the last release, release it first, or, only in a pre-release of the product, take its pre-release or the development commit. Ask for the composition, unless the request already decides it.
3. For a full release keep the order above. For a component to release first, follow `prepare-release` and `publish-release` in its repository, then come back. One acceptance at a time.
4. Check that the components fit together: a new API field or setting that the page needs exists in the pinned server; `config/config.json` uses only fields the pinned page knows, and `config/levels-v1.json` settings the pinned server accepts. If a new commit needs any other change here, such as in `tools/e2e/` or `config/config.json`, pin it first in a normal PR together with that change.
5. Propose the product version: the most significant change of any component, or of this repository, since the last release of the product. Rate the changes of a development commit by the table "Releases" in `AGENTS.md` of its repository. The first release has the version the Project part names. A further pre-release of the same version raises only N.
6. On a branch `chore/release-X.Y.Z` update:
   - each changed component with `scripts/pin.sh COMPONENT COMMIT`, which writes `config/release.json`, `compose.yaml` and `compose.build.yaml`. If it finds no image of the commit, stop. Run it again for a component whose commit was released after it was pinned;
   - `config/release.json`: `version` and `date`;
   - `CHANGELOG.md`: what a player notices first, then the component versions with links to their releases. Name each development component and link its comparison since the last release. The commands to start it come last: first with the file of the release, which needs no clone, then with a clone of the tag, for those who change levels or the configuration:

     ```bash
     curl -fLO https://github.com/dominik-skorka/gomoku-deploy/releases/download/vX.Y.Z/gomoku-X.Y.Z.yaml
     docker compose -f gomoku-X.Y.Z.yaml up -d --remove-orphans
     ```
   - `config/changelog.json`: a first entry with the same version and date, and in `changes` what a player notices, as short plain texts in English and Polish, the same changes in both. Take them from the player part of `CHANGELOG.md`, never more than it says. Remove the entry of an earlier pre-release of this version. Two rules for these texts, checked for each pair before Dominik sees them:
     - Impersonal: no text addresses the reader, with "you", "your", an imperative or, in Polish, the second person. Good: "A Medium changed in this browser stays as it was", „Średni zmieniony w tej przeglądarce pozostaje bez zmian”. Bad: "A Medium that you changed stays as you set it", „Średni zmieniony przez Ciebie pozostaje bez zmian”.
     - The Polish and the English text say the same: no fact, condition or limit is only in one of them. Good: "This works in Chrome and Edge", „Działa to w Chrome i Edge”. Bad: "This works in Chrome and Edge", „Działa to w Chrome”;
   - only for a full release, `config/test-report.json`: see step 7, and in the section of `CHANGELOG.md` a line of its own with the result and the link of the test report. `scripts/test_report.py` names the line it wants.
7. Only for a full release, fill in `config/test-report.json` for this version (rules: `docs/adr/0008-test-report.md`):
   - `manual`: one entry for each English text in `changes` of `config/changelog.json`, word for word; more entries for other changes. `result` is `passed` or `failed` with `who` and `date`, or `not tested` or `not needed` with a `reason`. Write `passed` only for what somebody said they tested; ask Dominik for what is missing, in one list of what to try, when he gets the candidate. A result that he got on the candidate counts for the release if point 4 of the order found no difference in what he tested;
   - the open issues with the label `bug` in the components and here: each is in `known_problems` (`issue`, `effect` for the player, `plan`, `p1`: true if the website must not be published with it, as the ADR defines; name each problem and your value to Dominik), or in `irrelevant` with the reason. Add known problems without that label;
   - `not_tested`: what nobody tested. Read the old list again instead of keeping it.
8. Run the checks of P3 on the images named by digest; do not test a local build instead. `scripts/check_play.sh` compares "About" with the manifest and plays on the server; open its screenshot `about.png` and check that it names the new versions of the page and of the server.
9. Open a Draft PR `chore(release): vX.Y.Z` with the table of step 2, the comparison link of every changed component, the evidence and known problems. The job `report` is not a required check, but on `main` nothing is published unless it passed at the last commit of the PR: wait for it, and after a rename of the PR rerun it. Every run on that commit counts: rerun a red one in its own run, do not close and reopen the PR. It shows the test report in the summary of its run: link it. Read it, look at each page of its PDF (artifact `test-report`), and correct `config/test-report.json` or the line in `CHANGELOG.md` if it fails for them; never leave out a bug or a missing test to change the result. Run `verify-change` and the independent review: this PR changes what runs.

## Output

- Report to Dominik in Polish: product version and kind, component table (old and new version), what a player notices with the Polish and English texts of `config/changelog.json`, the result of the test report with its link and what was not tested by hand, known problems, PR link and head SHA.
- One question: "Accept PR #N at <sha> and publish vX.Y.Z?"

## Stop

Stop at the choice of components if the request leaves it open, at each acceptance of a PR, and while Dominik tests the candidate. Never pin a commit that exists only on the branch of an open PR. Never call a release full if it contains a development component. A release is not a deployment.
