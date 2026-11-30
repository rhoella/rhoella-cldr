/**
 * Pack smoke, ESM side: plain import() of the installed tarball. The
 * data/ discovery anchor (dist/index.js beside data/) and the manifest
 * seals must verify exactly as a consumer sees them.
 */
import assert from "node:assert";
import * as cldr from "rhoella-cldr";

const count = cldr.verify();
const seal = cldr.manifest();
assert.strictEqual(count, Object.keys(seal.artifacts).length);
assert.ok(seal.locales.length > 0, "the manifest carries no locales");
// The accessors serve parsed, verified artifacts: an exact-key read.
const en = cldr.calendar("en");
assert.ok(en && en.gregorian && en.gregorian.months, "calendar('en') missing gregorian months");
console.log(`import(): ${count} artifacts verify (CLDR ${seal.cldr_release}; locales: ${seal.locales.join(" ")})`);
