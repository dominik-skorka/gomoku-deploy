# ADR 0008: Test report of a release

- Status: Accepted (by Dominik on 2026-12-31, with the plan of #108)
- Issue: [#108](https://github.com/dominik-skorka/gomoku-deploy/issues/108)

## Context

A release said what is new, but not what was tested.  The results were in the
logs of three repositories, manual tests in conversations, and known problems
were listed from memory: gomoku-web#71 was missing from those of 0.6.0.

## Alternatives

| Option | Pros | Cons |
|---|---|---|
| A. One page for a person, and the raw results as JUnit XML | Short to read, every number can be checked | Two files |
| B. Only a section in the text of the release | Nothing to download | No proof behind the numbers |
| C. An HTML report such as Allure | Charts, history | Needs a host and care; says nothing about known problems |

## Decision

Option A, for full versions only.  A release has `test-report-X.Y.Z.md`, the
same as `test-report-X.Y.Z.pdf`, and `test-results-X.Y.Z.zip`.  (In 0.8.0 the names
had no version, and there was no PDF: changed by Dominik on 2027-01-02,
[#139](https://github.com/dominik-skorka/gomoku-deploy/issues/139).)  The sections follow the test completion report of
ISO/IEC/IEEE 29119-3.

`scripts/test_report.py` makes the report and the results from what CI
found and from `config/test-report.json`, where the release pull request states what CI cannot
know: tests by hand, known problems, what nobody tested.

| Result | When |
|---|---|
| Rejected | A test failed, also one by hand; results or a scan are missing; an image or a crate has a vulnerability to repair without an accepted exception; a known problem has priority P1; an open bug is not mentioned; the text of the release names another result |
| Accepted with known problems | None of these, but there is a known problem, or a change was not tested by hand although it needs it |
| Accepted | None of these |

- "Rejected" fails the job `report`, in the pull request and before the
  publication.
- Each change that players read about needs an entry about its test by hand.
  `not needed` and `not tested` have a reason.
- Dominik accepts the preview in the summary of the CI run.  On `main` the open
  bugs are not read again: one reported in between neither changes nor stops
  what he accepted.  Therefore the job there first checks that `report` made a
  report and passed at the last commit of the pull request
  (`scripts/check_preview.sh`); it is not a required check.
- The scans are repeated on `main`, so a new vulnerability stops the
  publication.  Then the release is reverted, the vulnerability repaired or
  an exception accepted, and the release prepared again: running the job again
  would use the files of the old commit.
- P1 is a problem with which the website must not be published: a game cannot be
  started or finished, a wrong result, a saved game or a level is lost, or a
  security risk for players or hosts without an accepted exception.  Dominik decides in case of doubt.
- The components attach their own results to their releases, so nothing is
  tested twice.
- The checks of the website write `ok` and `FAILED` lines, which become JUnit
  XML.  A check that stops without such a line fails its job, and without that
  job there is neither a report nor a release.
- `tools/e2e/report_pdf.mjs` makes the PDF from the finished Markdown file, with
  `marked` and the Chromium of the browser checks, so both say the same.  Pandoc
  would need LaTeX, and a PDF library a second description of the layout.
  Without the PDF `report` fails.

## Consequences

- A full version needs components whose releases have `test-results.zip`:
  gomoku-rs after 0.2.1 and gomoku-web after 0.7.0, the first with the results
  in WebKit, the engine of Safari
  ([#141](https://github.com/dominik-skorka/gomoku-deploy/issues/141)).
- A release takes about four minutes longer, for the scans.
- `config/` is part of the image of the edge, so a site also serves
  `/config/test-report.json`.  It holds nothing that the repository does not show.
- The report names the commit of the edge, not its digest, which is known only
  after publishing; the text of the release has it.
- Running all jobs of a published release again makes other files (they contain
  durations, and the PDF the time of its making), and
  `release` then fails.  Run only the failed job again.

## Validation

`scripts/test_test_report.py` tries every rule of the result, and the check of
the pull request; `tools/e2e/report_pdf.test.mjs` compares the PDF with its source.
