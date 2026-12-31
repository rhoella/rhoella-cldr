/**
 * rhoella-cldr — ESM entry. Anchors the core loader to the installed
 * package's data/ directory via import.meta.url (the compiled
 * dist/index.js sits beside data/ — the source ts/src/index.ts is two
 * hops up, and the walk-up resolver handles both layouts). The CJS
 * entry (index.cjs.ts) binds the same core with __dirname.
 */
import { fileURLToPath } from "node:url";
import { createApi, resolveDataDir } from "./core.js";

const here = fileURLToPath(import.meta.url);

const api = createApi((explicit?: string) => resolveDataDir(here, explicit));

export const { artifactsPath, manifest, loadArtifact, artifactBytes, verify, locales, calendar, rbnf, pluralRules, listPatterns, numberSymbols } = api;

export { CldrDataError } from "./core.js";
export type { Seal, CldrManifest, DataDir } from "./core.js";
// The verified on-demand HTTP loader (rhoella-cldr/fetch carries no
// Node-only imports — import it directly in browser bundles).
export { remote, RemoteCldr } from "./fetch.js";
export type { BakedSeal, FetchLike, FetchResponse, RemoteCldrApi, RemoteManifest, RemoteOptions } from "./fetch.js";
