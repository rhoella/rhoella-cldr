/**
 * Pack smoke, CommonJS side: plain require() of the installed tarball.
 * The data/ discovery anchor (dist/index.cjs beside data/) and the
 * manifest seals must verify exactly as a consumer sees them.
 */
const cldr = require("rhoella-cldr");

const count = cldr.verify();
const seal = cldr.manifest();
const listed = Object.keys(seal.artifacts).length;
if (count !== listed) {
  throw new Error(`verify() served ${count} artifacts, the manifest lists ${listed}`);
}
if (!Array.isArray(seal.locales) || seal.locales.length === 0) {
  throw new Error("the manifest carries no locales");
}
console.log(`require(): ${count} artifacts verify (CLDR ${seal.cldr_release}; locales: ${seal.locales.join(" ")})`);
