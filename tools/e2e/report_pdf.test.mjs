// Tests report_pdf.mjs: the PDF says what the Markdown file says.
//
//   node --test tools/e2e/report_pdf.test.mjs
//
// Needs the browser of Playwright, and pdftotext and pdfinfo (poppler-utils).

import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import { existsSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";

const SCRIPT = new URL("report_pdf.mjs", import.meta.url).pathname;
const LINKS = ["https://example.com/releases/tag/v0.4.0", "https://example.com/issues/55"];
const MANUAL = Array.from({ length: 40 }, (_, i) => [`Change ${i} of "Master" \\| more, zażółć`, "passed", `Dominik, day ${i}`]);

const row = (cells) => `| ${cells.join(" | ")} |`;
const REPORT = `# Test report: Gomoku 9.8.7

> Preview. The files are made again.

**Result: accepted with known problems.**

|  |  |
|---|---|
| Components | [gomoku-rs 0.4.0](${LINKS[0]}) |

## Changes and their tests by hand

| Change | Result | Who and when, or why not |
|---|---|---|
${MANUAL.map(row).join("\n")}

## Automated tests

| Suite | Passed | Failed | Skipped |
|---|---|---|---|
| Rust server | 649 | 0 | 1 |

## Security

- Accepted exceptions until 2027-03-31: ${Array.from({ length: 20 }, (_, i) => `GHSA-3752-7rr2-${1000 + i}`).join(", ")}.

## Known problems

| Problem | Effect |
|---|---|
| [gomoku-deploy#55](${LINKS[1]}) | None & nothing |
| The <title> of the tab | A <textarea>, <!-- a note --> and <b>bold</b> |

## Not tested

- <dialog> in Safari
- The <code> tag, and <title too
- \`linux/arm64\`
`;

// Each line of the report as a reader sees it.
const LINES = REPORT.split("\n")
  .filter((line) => !/^[|\s-]*$/.test(line))
  .map((line) =>
    line
      .replace(/^(#+|-|>) /, "")
      .replace(/\[([^\]]+)\]\([^)]+\)/g, "$1")
      .replace(/\*\*|`/g, "")
      .replace(/(?<!\\)\|/g, " ")
      .replace(/\\\|/g, "|"),
  );

function make(t, text) {
  const directory = mkdtempSync(join(tmpdir(), "report-"));
  t.after(() => rmSync(directory, { recursive: true }));
  const source = join(directory, "test-report-9.8.7.md");
  writeFileSync(source, text);
  const done = spawnSync(process.execPath, [SCRIPT, source], { encoding: "utf-8" });
  return { ...done, pdf: source.replace(".md", ".pdf") };
}

test("the text, the numbers and the links are those of the Markdown file", (t) => {
  const { status, stderr, pdf } = make(t, REPORT);
  assert.equal(status, 0, stderr);
  const squeezed = (text) => text.replace(/\s/g, "");
  const found = squeezed(execFileSync("pdftotext", ["-layout", pdf, "-"], { encoding: "utf-8" }));
  assert.equal(LINES.length, 59);
  for (const line of LINES) assert.ok(found.includes(squeezed(line)), `${line} is missing`);
  const links = execFileSync("pdfinfo", ["-url", pdf], { encoding: "utf-8" });
  for (const link of LINKS) assert.ok(links.includes(link), `${link} is missing`);
  const about = execFileSync("pdfinfo", [pdf], { encoding: "utf-8" });
  assert.match(about, /Title: +Test report: Gomoku 9\.8\.7/);
  assert.match(about, /Page size: .*A4/);
});

test("a report wider than the page is refused", (t) => {
  const { status, stderr, pdf } = make(t, `${REPORT}\n| A | B |\n|---|---|\n| [${"x".repeat(200)}](${LINKS[0]}) | b |\n`);
  assert.equal(status, 1);
  assert.match(stderr, /pixels wide/);
  assert.ok(!existsSync(pdf));
});

test("a file without a title is refused", (t) => {
  const { status, stderr } = make(t, "nothing\n");
  assert.equal(status, 1);
  assert.match(stderr, /has no title/);
});
