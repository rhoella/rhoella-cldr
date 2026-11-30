/**
 * The RHOELLA_CLDR_DATA environment override (spawned as a separate
 * process by test_seal.ts, so the override applies before the module
 * import): the loader must resolve the data directory from the env.
 */
import assert from "node:assert";
import * as fs from "node:fs";
import { test } from "node:test";
import { artifactsPath, verify } from "./src/index.js";

test("RHOELLA_CLDR_DATA overrides package-relative discovery", () => {
  const dir = artifactsPath();
  assert.strictEqual(dir, process.env.RHOELLA_CLDR_DATA);
  assert.ok(fs.existsSync(dir));
  assert.ok(verify() > 0);
});
