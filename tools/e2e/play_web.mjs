// Plays the page of the running site against its real servers.
//
//   node tools/e2e/play_web.mjs games|rate-limit [URL]
//
// `games` compares "About" with the manifest, plays a game on each shipped
// level on each server that the page offers, changes level settings and opens the
// page with levels saved for a server that it no longer offers; it needs a site
// without rate limits.  `rate-limit` uses up the limit of each offered server
// and needs one with limits.  scripts/check_play.sh
// starts the site for both.  URL is http://localhost:8080 unless given.
//
// Screenshots go to tools/e2e/screenshots.  PW_CHROMIUM_PATH names an
// installed Chromium, if Playwright's own is not installed.  BUILT_REVISIONS,
// an object as JSON, names what each component was built from, if not from the
// commit in the manifest.  NODE_EXTRA_CA_CERTS names the certificate authority
// of a test site; the browser then takes any certificate.
//
// Exit status 0: every check passed.

import assert from "node:assert/strict";
import { mkdirSync } from "node:fs";
import { readFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { chromium, expect } from "@playwright/test";

const [mode, site = "http://localhost:8080"] = process.argv.slice(2);
if (!["games", "rate-limit"].includes(mode)) {
  console.error("usage: node tools/e2e/play_web.mjs games|rate-limit [URL]");
  process.exit(2);
}
const out = fileURLToPath(new URL("screenshots", import.meta.url));

/** Longest wait for a move: the server's limit of 10 s for a search, and some more. */
const MOVE_TIMEOUT = 30_000;
/** The "human": weak, so that a game ends, but it blocks and wins when it can. */
const HUMAN = { brain: "negamax", brain_overrides: { depth: 1 } };
/** More moves than any limit that the check expects to reach. */
const MANY_MOVES = 200;
const SIZE = 15;
const BLACK = 1;
const WHITE = 2;

/** The servers of the site by component; the page may offer only some of them. */
const SERVERS = { "gomoku-rs": "/" };

// `/` is the page's own origin: `${"/"}/v1` would be another host.
const prefix = (base) => base.replace(/\/$/, "");
const address = (base) => prefix(new URL(base, site).href);

const requestMove = (api, body) =>
  fetch(`${api}/v1/move`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify(body),
  });

async function postMove(api, body) {
  const response = await requestMove(api, body);
  assert.equal(response.status, 200, `${await response.clone().text()}`);
  return (await response.json()).move;
}

async function getJson(url) {
  const response = await fetch(url);
  assert.equal(response.status, 200, url);
  return response.json();
}

/**
 * Runs `run` on a new page (with its own storage) and returns its result.
 *
 * The page gets `config` instead of the site's config.json, and finds
 * `storage` as what an earlier visit saved in the browser.
 *
 * `run` also gets `moves`, the replies to the page's move requests. It fails
 * at once on what must not happen: a status of 400 or more that is not in
 * `allowed`, a failed request, an exception, or an error in the console.
 */
async function withPage(browser, config, name, run, { allowed = [], storage = {} } = {}) {
  const context = await browser.newContext({
    locale: "en-US",
    viewport: { width: 1280, height: 900 },
    ignoreHTTPSErrors: Boolean(process.env.NODE_EXTRA_CA_CERTS),
  });
  const page = await context.newPage();
  await context.addInitScript((entries) => {
    // A reload keeps what the page has saved since.
    for (const [key, value] of entries) if (localStorage.getItem(key) === null) localStorage.setItem(key, value);
  }, Object.entries(storage).map(([key, value]) => [key, JSON.stringify(value)]));
  // Playwright cannot answer the dialogs in which the page asks where to save a
  // game.  Without them the page downloads it, as in browsers that have none.
  await context.addInitScript(() => {
    Object.assign(window, { showSaveFilePicker: undefined, showOpenFilePicker: undefined });
  });
  await page.route("**/config/config.json", (route) => route.fulfill({ json: config }));
  const moves = [];
  const problems = [];
  const firstProblem = Promise.withResolvers();
  firstProblem.promise.catch(() => {}); // also when it comes after `run`
  const report = (problem) => {
    problems.push(problem);
    firstProblem.reject(new Error("the page has a problem"));
  };
  page.on("pageerror", (error) => report(`exception: ${error}`));
  page.on("console", (message) => {
    // The browser itself reports a reply such as 429 here.
    const expected = allowed.some((status) => message.text().includes(`status of ${status}`));
    if (message.type() === "error" && !expected) report(`console: ${message.text()}`);
  });
  page.on("requestfailed", (request) => report(`failed: ${request.url()} ${request.failure()?.errorText}`));
  page.on("response", async (response) => {
    const status = response.status();
    const { pathname } = new URL(response.url());
    if (status >= 400 && !allowed.includes(status)) report(`status ${status}: ${pathname}`);
    if (!pathname.endsWith("/v1/move")) return;
    try {
      moves.push({ status, pathname, request: response.request().postDataJSON(), reply: await response.json() });
    } catch (error) {
      report(`status ${status}: ${pathname}: ${error}`);
    }
  });
  try {
    const work = async () => {
      await page.goto(site);
      return run(page, moves);
    };
    const result = await Promise.race([work(), firstProblem.promise]);
    assert.deepEqual(problems, []);
    return result;
  } catch (error) {
    await screenshot(page, `failed-${name.replace(/\W+/g, "-")}`).catch(() => {}); // the page may be gone
    const last = moves.length > 0 ? JSON.stringify(moves.at(-1).reply) : "none";
    error.stack = [...problems, `last reply to a move request: ${last}`, error.stack].join("\n");
    throw error;
  } finally {
    await context.close();
  }
}

const visibleButton = (page, name) => page.getByRole("button", { name }).filter({ visible: true }).first();
const moveItems = (page) =>
  page.getByRole("list", { name: "Moves" }).filter({ visible: true }).getByRole("listitem");
const screenshot = (page, name) => page.screenshot({ path: path.join(out, `${name}.png`), animations: "disabled" });

/** Starts a game of `black` against `white`: "Human" or the label of a level. */
async function startGame(page, black, white) {
  await visibleButton(page, "New game").click();
  const dialog = page.getByRole("dialog");
  for (const [colour, player] of [
    [/Black/, black],
    [/White/, white],
  ]) {
    const group = dialog.getByRole("group", { name: colour });
    await group.getByText(player === "Human" ? "Human" : "Computer", { exact: true }).click();
    if (player === "Human") continue;
    // The list also names the time a move takes.
    const levels = group.locator("select");
    const texts = await levels.locator("option").allTextContents();
    await levels.selectOption({ label: texts.find((text) => text.startsWith(player)) });
  }
  await dialog.getByRole("button", { name: "Start" }).click();
  await expect(dialog).toBeHidden();
}

/** Clicks the point (row, col): the board has a margin of one cell width around the lines. */
async function clickPoint(page, { row, col }) {
  const box = await page.getByRole("application").boundingBox();
  assert(box, "the board is not visible");
  const at = (index) => (1 + index) / (SIZE + 1);
  await page.mouse.click(box.x + at(col) * box.width, box.y + at(row) * box.height);
}

/** Whether the stone at (row, col) is in a line of five or more. */
function wins(grid, { row, col }) {
  const stone = grid[row][col];
  return [
    [0, 1],
    [1, 0],
    [1, 1],
    [1, -1],
  ].some(([dr, dc]) => {
    const run = (sign) => {
      let n = 0;
      while (grid[row + sign * (n + 1) * dr]?.[col + sign * (n + 1) * dc] === stone) n++;
      return n;
    };
    return run(1) + 1 + run(-1) >= 5;
  });
}

const assertServer = ({ pathname }, level) =>
  assert.equal(pathname, `${prefix(level.server.base)}/v1/move`, "another server was asked");

/**
 * From now on closes the window at the end of a game when it is in the way.
 * Only for a game that is over: anywhere else the window is a fault.  Versions
 * of the page up to 0.3.0 do not have it.
 */
const closeGameOver = (page) =>
  page.addLocatorHandler(page.getByRole("dialog", { name: "Game over" }), (dialog) =>
    dialog.getByRole("button", { name: "Show board" }).click(),
  );

/** A whole game on a level, human against computer, the human with `colour`. */
async function playGame(page, moves, level, colour) {
  const { api, label } = level;
  await startGame(page, ...(colour === BLACK ? ["Human", label] : [label, "Human"]));
  const grid = Array.from({ length: SIZE }, () => Array(SIZE).fill(0));
  let played = 0;
  let result;
  while (!result) {
    const side = played % 2 === 0 ? BLACK : WHITE;
    let move;
    if (side === colour) {
      move = await postMove(api, { board: { size: SIZE, grid }, side_to_move: side, ...HUMAN });
      await clickPoint(page, move);
    }
    played++;
    // Not the exact number: the computer may have replied to a click already.
    await expect(moveItems(page).nth(played - 1)).toBeVisible({ timeout: MOVE_TIMEOUT });
    if (side !== colour) {
      await expect.poll(() => moves.length).toBe(Math.ceil((colour === BLACK ? played - 1 : played) / 2));
      const { request, reply } = moves.at(-1);
      assertServer(moves.at(-1), level);
      assert.equal(request.brain, level.brain);
      assert.deepEqual(request.brain_overrides, level.overrides);
      assert.deepEqual(request.board.grid, grid, "the page and the script have different boards");
      assert.equal(request.side_to_move, side);
      move = reply.move;
    }
    assert.equal(grid[move.row][move.col], 0, "a move to an occupied point");
    grid[move.row][move.col] = side;
    if (wins(grid, move)) result = side === colour ? "You won!" : "The computer won";
    else if (played === SIZE * SIZE) result = "Draw — the board is full";
  }
  await expect(page.getByTestId("game-status")).toHaveText(result);
  await closeGameOver(page);
  await expect(page.getByTestId("stone")).toHaveCount(played);
  if (!result.startsWith("Draw")) assert((await page.getByTestId("winning-stone").count()) >= 5);
  await screenshot(page, `game-${level.id}`);
  const downloading = page.waitForEvent("download");
  await visibleButton(page, "Save game").click();
  const saved = JSON.parse(await readFile(await (await downloading).path(), "utf8"));
  assert.equal(saved.moves.length, played, "the saved game has other moves");
  return `${result} after ${played} moves`;
}

/** The settings in `value` that are not objects, with their paths. */
function leaves(value, prefix = []) {
  if (value === null || typeof value !== "object") return [[prefix, value]];
  return Object.entries(value).flatMap(([key, inner]) => leaves(inner, [...prefix, key]));
}

const openLevels = async (page, label) => {
  await page.getByRole("button", { name: "Difficulty levels" }).click();
  const dialog = page.getByRole("dialog", { name: "Difficulty levels" });
  await dialog.getByRole("tab", { name: label }).click();
  return dialog;
};

/** Unfolds the section "Advanced", which versions of the page up to 0.2.0 do not have. */
const openAdvanced = async (dialog) => {
  const title = dialog.getByTestId("advanced").locator("> summary");
  if ((await title.count()) > 0) await title.click();
};

/**
 * The Level settings dialog of a level: it shows every setting of the
 * server, and `value` for the setting `changed` gets into the next move
 * request, also after a reload.
 */
async function checkSettings(page, moves, level, changed, value, servers) {
  const { api, label } = level;
  const { settings } = await getJson(`${api}/v1/brains/${level.brain}/settings`);
  let dialog = await openLevels(page, label);
  await expect(dialog.getByLabel("Algorithm")).toHaveValue(
    servers.length > 1 ? `${level.server.id}/${level.brain}` : level.brain,
  );
  const shown = new Set();
  const unset = [];
  for (const [name, serverValue] of leaves({ ...settings, ...level.overrides })) {
    const id = `param-${name.join("-")}`;
    // An unset group (`fallback`) shows the defaults of its schema instead.
    if (serverValue === null) {
      unset.push(id);
      continue;
    }
    await expect(dialog.locator(`#${id}`), name.join(".")).toHaveValue(String(serverValue));
    shown.add(id);
  }
  assert(shown.size > 0);
  const fields = await dialog.locator("[id^=param-]").evaluateAll((elements) => elements.map(({ id }) => id));
  const extra = fields.filter((id) => !shown.has(id) && !unset.some((group) => id.startsWith(group)));
  assert.deepEqual(extra, [], "fields without a value from the server");

  await openAdvanced(dialog);
  const input = dialog.locator(`#param-${changed.join("-")}`);
  const group = dialog.getByTestId(`group-${changed[0]}`);
  if (changed.length > 1) await group.locator("summary").click();
  assert.notEqual(await input.inputValue(), String(value), "the check needs another value");
  if (typeof value === "boolean") await input.selectOption(String(value));
  else await input.fill(String(value));
  await expect(dialog.getByTestId(`param-${changed.join("-")}`)).toHaveAttribute("data-changed", "true");
  await screenshot(page, `settings-${level.id}`);
  await dialog.getByRole("button", { name: "Close" }).click();

  await page.reload();
  dialog = await openLevels(page, label);
  await expect(dialog.locator(`#param-${changed.join("-")}`)).toHaveValue(String(value));
  await dialog.getByRole("button", { name: "Close" }).click();

  // A setting in a group is sent with its whole group.
  const [top, ...inner] = changed;
  const expected = { ...level.overrides, [top]: value };
  if (inner.length > 0) {
    expected[top] = structuredClone(settings[top]);
    const last = inner.pop();
    inner.reduce((node, key) => node[key], expected[top])[last] = value;
  }
  await startGame(page, label, "Human");
  await expect(moveItems(page)).toHaveCount(1, { timeout: MOVE_TIMEOUT });
  await expect.poll(() => moves.length).toBe(1);
  assertServer(moves[0], level);
  assert.deepEqual(moves[0].request.brain_overrides, expected);
  return `${shown.size} settings shown; ${changed.join(".")} = ${value} sent`;
}

/** What "About" says of a component built from `built`, a commit or the path of a checkout. */
function aboutState(name, built, wanted) {
  const revision = name === "gomoku-web" ? built.slice(0, 12) : built; // all that the page keeps
  if (!/^[0-9a-f]{7,40}(-dirty)?$/.test(revision)) return "without a known commit";
  // The page does not take a shorter hash for the same commit.
  return revision.length >= 12 && wanted.startsWith(revision) ? "part of this version" : "differs from this version";
}

/** "About" compares what is running with the manifest. */
async function checkAbout(page, servers) {
  const manifest = await getJson(new URL("config/release.json", site));
  const built = JSON.parse(process.env.BUILT_REVISIONS || "{}");
  const rows = [["Page", "gomoku-web"]];
  for (const { base, label } of servers) {
    const api = address(base);
    const [{ name }] = (await getJson(`${api}/v1/brains`)).brains;
    const { engine } = await getJson(`${api}/v1/brains/${name}/settings`);
    rows.push([`${label} server`, engine.name]);
  }
  const offered = (name) => !(name in SERVERS) || servers.some(({ base }) => base === SERVERS[name]);
  assert.deepEqual(rows.map(([, name]) => name).sort(), Object.keys(manifest.components).filter(offered).sort());

  // The first: a newer page has more buttons there.
  await page.getByRole("contentinfo").getByRole("button").first().click();
  const dialog = page.getByRole("dialog", { name: "About" });
  await expect(dialog.getByTestId("about-site")).toContainText(`Gomoku ${manifest.version}`);
  const others = [];
  for (const [label, name] of rows) {
    const { version, commits_after: after, revision } = manifest.components[name];
    const row = dialog.getByRole("listitem").filter({ hasText: label });
    const state = aboutState(name, built[name] ?? revision, revision);
    await expect(row).toContainText(state);
    if (state !== "part of this version") {
      others.push(`${name} ${state}`);
      continue;
    }
    await expect(row).toContainText(revision.slice(0, 12));
    // Before its first release a component shows the version of its own.
    if (version !== "0.0.0") await expect(row).toContainText(after > 0 ? `${version} +${after}` : version);
  }
  await screenshot(page, "about");
  return [`${manifest.version}, ${rows.length - others.length} components as in the manifest`, ...others].join(", ");
}

/**
 * What a browser saved for a server that the page no longer offers: the player's own
 * level is not listed, a changed level is as shipped, and the default level
 * plays instead of the chosen one.
 */
const REMOVED_SERVER = {
  "gomoku.ownLevels": [{ id: "own-old", label: "Old own level", api: "removed", brain: "random", overrides: {} }],
  "gomoku.levels": { master: { api: "removed", brain: "random", overrides: {} } },
  "gomoku.settings": {
    size: SIZE,
    winLength: 5,
    black: { kind: "engine", preset: "own-old" },
    white: { kind: "human", preset: "own-old" },
  },
};

async function checkRemovedServer(page, moves, { config, servers, texts }) {
  const label = (id) => config.levels.find((level) => level.id === id).label ?? texts.levels[id].label;
  const master = config.levels.find(({ id }) => id === "master");
  const dialog = await openLevels(page, label("master"));
  await expect(dialog.getByRole("tab")).toHaveText(config.levels.map(({ id }) => new RegExp(label(id))));
  const algorithm = dialog.getByLabel("Algorithm");
  await expect(algorithm).toHaveValue(servers.length > 1 ? `${master.api}/${master.brain}` : master.brain);
  // Only the engines of the offered servers.
  const engines = [];
  for (const { base } of servers) {
    engines.push(...(await getJson(`${address(base)}/v1/brains`)).brains.map(({ name }) => name));
  }
  // Until a server answers, the page lists only the engine of the level.
  const options = () =>
    algorithm.locator("option").evaluateAll((all) => all.map(({ value }) => value.split("/").at(-1)).sort());
  await expect.poll(options).toEqual(engines.sort());
  await screenshot(page, "removed-server");
  await dialog.getByRole("button", { name: "Close" }).click();

  // As the dialog proposes it: the level that was chosen is gone.
  await visibleButton(page, "New game").click();
  await page.getByRole("dialog").getByRole("button", { name: "Start" }).click();
  await expect(moveItems(page)).toHaveCount(1, { timeout: MOVE_TIMEOUT });
  await expect.poll(() => moves.length).toBe(1);
  const level = config.levels.find(({ id }) => id === config.defaultLevel);
  assertServer(moves[0], { server: servers.find(({ id }) => id === level.api) });
  assert.equal(moves[0].request.brain, level.brain);
  assert.deepEqual(moves[0].request.brain_overrides, level.overrides);
  return `${config.levels.length} levels as shipped, and ${label(level.id)} plays`;
}

/** The page waits and goes on by itself when the limit of the server is used up. */
async function checkRateLimit(page, moves, level) {
  const body = { board: { size: SIZE }, side_to_move: BLACK, brain: "random" };
  let used = 0;
  let status;
  while ((status = (await requestMove(level.api, body)).status) === 200) {
    used++;
    assert(used < MANY_MOVES, "the server has no limit");
  }
  assert.equal(status, 429);
  await startGame(page, level.label, "Human");
  await expect(page.getByText("Too many requests.").filter({ visible: true }).first()).toBeVisible();
  await screenshot(page, `rate-limit-${level.id}`);
  assertServer(moves[0], level);
  assert.equal(moves[0].status, 429);
  await expect(moveItems(page)).toHaveCount(1, { timeout: 90_000 });
  await expect.poll(() => moves.length).toBe(2);
  assert.equal(moves[1].status, 200);
  return `429 after ${used} moves, then a move without a click`;
}

/** The site's configuration with each level on each server, and those levels. */
async function levelsOnAllServers() {
  const config = await getJson(new URL("config/config.json", site));
  const texts = await getJson(new URL("locales/en.json", site));
  const levels = config.apis.flatMap((server) =>
    config.levels.map((level) => ({
      ...level,
      id: `${level.id}-${server.id}`,
      label: `${level.label ?? texts.levels[level.id].label} (${server.label})`,
      api: server.id,
    })),
  );
  const page = { ...config, defaultLevel: levels[0].id, levels };
  const played = levels.map((level) => {
    const server = config.apis.find(({ id }) => id === level.api);
    return { ...level, server, api: address(server.base) };
  });
  return { config: page, shipped: { config, servers: config.apis, texts }, servers: config.apis, levels: played };
}

async function main() {
  mkdirSync(out, { recursive: true });
  const { config, shipped, servers, levels } = await levelsOnAllServers();
  const browser = await chromium.launch({ executablePath: process.env.PW_CHROMIUM_PATH || undefined });

  let failed = false;
  const check = async (name, run, { site: served = config, ...options } = {}) => {
    const start = Date.now();
    const outcome = await withPage(browser, served, name, run, options).then(
      (text) => `ok    ${name}: ${text}`,
      (error) => {
        failed = true;
        return `FAIL  ${name}: ${error.stack}`;
      },
    );
    console.log(`${outcome} (${((Date.now() - start) / 1000).toFixed(1)} s)`);
  };

  if (mode === "rate-limit") {
    // Mostly waiting, so side by side.
    await Promise.all(
      servers.map((server) => {
        const level = levels.find((level) => level.server === server);
        return check(`rate limit of ${server.label}`, (page, moves) => checkRateLimit(page, moves, level), {
          allowed: [429],
        });
      }),
    );
  } else {
    await check("about", (page) => checkAbout(page, servers));
    for (const [index, level] of levels.entries()) {
      const colour = index % 2 === 0 ? BLACK : WHITE;
      const name = `game on ${level.label}, human ${colour === BLACK ? "black" : "white"}`;
      await check(name, (page, moves) => playGame(page, moves, level, colour));
    }
    for (const server of servers) {
      for (const [brain, setting, value] of [
        ["negamax", ["depth"], 1],
        ["alphabeta", ["max_candidates"], 7],
        ["threat", ["threats", "own", "fours"], false],
      ]) {
        const level = levels.findLast((level) => level.brain === brain && level.server === server);
        assert(level, `no level plays ${brain}`);
        await check(`settings of ${level.label} (${brain})`, (page, moves) =>
          checkSettings(page, moves, level, setting, value, servers),
        );
      }
    }
    await check("levels saved for a removed server", (page, moves) => checkRemovedServer(page, moves, shipped), {
      site: shipped.config,
      storage: REMOVED_SERVER,
    });
  }
  await browser.close();
  console.log(`Screenshots: ${out}`);
  return failed ? 1 : 0;
}

main().then(
  (status) => process.exit(status),
  (error) => {
    console.error(error);
    process.exit(1);
  },
);
