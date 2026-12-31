// Checks a file with difficulty levels against config/levels-v1.schema.json, the
// description that other clients of the game rely on.
//
//   node tools/e2e/check_levels.mjs [FILE]
//
// FILE is config/levels-v1.json unless given.  What a schema cannot say (an id
// used twice, an unknown default level) is checked by scripts/check_release.sh.

import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import Ajv2020 from "ajv/dist/2020.js";

const inConfig = (name) => fileURLToPath(new URL(`../../config/${name}`, import.meta.url));
const read = (file) => JSON.parse(readFileSync(file, "utf8"));

const schema = read(inConfig("levels-v1.schema.json"));
const validate = new Ajv2020({ allErrors: true }).compile(schema);

/** What is wrong with `levels`, the content of a file; empty if nothing is. */
export function problemsOf(levels) {
  if (!validate(levels)) return validate.errors.map((e) => `${e.instancePath || "the file"} ${e.message}`);
  // Clients ignore a field that they do not know, so here it is a slip.
  const unknown = (value, { properties }, where) =>
    Object.keys(value)
      .filter((key) => !(key in properties))
      .map((key) => `${where} has the unknown field ${key}`);
  return [
    ...unknown(levels, schema, "the file"),
    ...levels.levels.flatMap((level, i) => unknown(level, schema.$defs.level, `/levels/${i}`)),
  ];
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const file = process.argv[2] ?? inConfig("levels-v1.json");
  const problems = problemsOf(read(file));
  for (const problem of problems) console.error(`FAILED: ${file}: ${problem}`);
  if (problems.length > 0) process.exit(1);
  console.log(`ok    ${file} is as its schema says`);
}
