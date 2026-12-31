// node --test tools/e2e/check_levels.test.mjs

import assert from "node:assert/strict";
import test from "node:test";
import { problemsOf } from "./check_levels.mjs";

const level = { id: "a", brain: "threat", overrides: {} };
const file = (change = {}, rest = {}) => ({ defaultLevel: "a", levels: [{ ...level, ...change }], ...rest });

test("takes a level with and without the optional fields", () => {
  assert.deepEqual(problemsOf(file()), []);
  assert.deepEqual(problemsOf(file({ label: "Zażółć", typicalSeconds: 0.5, overrides: { depth: 2 } })), []);
});

for (const [name, content, problem] of [
  ["no engine", file({ brain: undefined }), "/levels/0 must have required property 'brain'"],
  ["an empty engine", file({ brain: "" }), "/levels/0/brain must NOT have fewer than 1 characters"],
  ["no settings", file({ overrides: undefined }), "/levels/0 must have required property 'overrides'"],
  ["settings that are a list", file({ overrides: [] }), "/levels/0/overrides must be object"],
  ["an id with a space", file({ id: "a b" }), '/levels/0/id must match pattern "^[A-Za-z0-9_-]+$"'],
  ["a blank name", file({ label: " " }), '/levels/0/label must match pattern "\\S"'],
  ["a time below zero", file({ typicalSeconds: -1 }), "/levels/0/typicalSeconds must be >= 0"],
  ["no levels", file({}, { levels: [] }), "/levels must NOT have fewer than 1 items"],
  ["no default level", { levels: [level] }, "the file must have required property 'defaultLevel'"],
  ["a level with a server", file({ api: "rust" }), "/levels/0 has the unknown field api"],
  ["another field of the file", file({}, { apis: [] }), "the file has the unknown field apis"],
]) {
  // As read from a file: without the fields that are undefined.
  test(`refuses ${name}`, () => assert.deepEqual(problemsOf(JSON.parse(JSON.stringify(content))), [problem]));
}
