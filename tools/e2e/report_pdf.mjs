// Makes the PDF of a test report from its Markdown file (docs/adr/0008-test-report.md).
//
//   node tools/e2e/report_pdf.mjs report/test-report-X.Y.Z.md
//
// Writes the .pdf beside it.  Needs the browser of Playwright, like play_web.mjs.

import { readFile } from "node:fs/promises";

import { chromium } from "@playwright/test";
import { marked } from "marked";

const WIDTH = 688; // CSS pixels of an A4 page between its margins of 14 mm

const STYLE = `
body { margin: 0; color: #1f2328; font: 9pt/1.38 "Liberation Sans", "Noto Sans", sans-serif; }
h1 { margin: 0 0 8pt; font-size: 18pt; }
h2 { margin: 12pt 0 5pt; font-size: 12.5pt; break-after: avoid; }
p { break-after: avoid; }
blockquote { margin: 0; color: #57606a; }
ul { margin: 4pt 0; padding-left: 16pt; }
/* One pixel less: else the page cuts the border on the right. */
table { width: calc(100% - 1px); margin: 0 0 8pt; border-collapse: collapse; }
th, td { padding: 2.5pt 5pt; border: .6pt solid #d0d7de; text-align: left; vertical-align: top; overflow-wrap: break-word; }
th { background: #f6f8fa; }
thead:not(:has(th:not(:empty))) { display: none; }
tr, li { break-inside: avoid; }
a { color: #0550ae; text-decoration: none; }
table a { white-space: nowrap; }
code { font-size: 8.5pt; }
`;

const FOOTER = `
<div style="display: flex; justify-content: space-between; width: 100%; margin: 0 14mm; font: 8px sans-serif; color: #57606a">
  <span class="title"></span>
  <span><span class="pageNumber"></span> / <span class="totalPages"></span></span>
</div>`;

// A tag in the report is text about a page.  As a real tag, `<title>` would hide
// all that follows it.
marked.use({ tokenizer: { html: () => undefined, tag: () => undefined } });
const escaped = (text) => text.replaceAll("&", "&amp;").replaceAll("<", "&lt;");

const source = process.argv[2];
if (!source?.endsWith(".md")) {
  console.error("usage: report_pdf.mjs REPORT.md");
  process.exit(2);
}
const text = await readFile(source, "utf-8");
const title = text.match(/^# (.+)$/m)?.[1];
if (!title) throw new Error(`${source} has no title`);

const browser = await chromium.launch({ executablePath: process.env.PW_CHROMIUM_PATH || undefined });
try {
  // The report is only text: nothing in it may run or load anything.
  const context = await browser.newContext({
    javaScriptEnabled: false,
    offline: true,
    viewport: { width: WIDTH, height: 1000 },
  });
  const page = await context.newPage();
  await page.emulateMedia({ media: "print" });
  await page.setContent(
    `<!doctype html><html lang="en"><meta charset="utf-8"><title>${escaped(title)}</title><style>${STYLE}</style>${marked.parse(text)}</html>`,
  );
  const width = await page.evaluate(() => document.documentElement.scrollWidth);
  if (width > WIDTH) throw new Error(`the report is ${width} pixels wide, a page only ${WIDTH}`);
  const path = source.replace(/\.md$/, ".pdf");
  await page.pdf({
    path,
    format: "A4",
    margin: { top: "13mm", right: "14mm", bottom: "15mm", left: "14mm" },
    printBackground: true,
    displayHeaderFooter: true,
    headerTemplate: "<span></span>",
    footerTemplate: FOOTER,
    tagged: true,
    outline: true,
  });
  console.log(`ok    ${path}`);
} finally {
  await browser.close();
}
