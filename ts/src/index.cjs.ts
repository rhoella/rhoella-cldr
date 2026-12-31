/**
 * rhoella-cldr — CJS entry. Anchors the core loader to the installed
 * package's data/ directory via __dirname (the finalized dist/index.cjs
 * sits beside data/, so one hop up). Compiles to dist/cjs/, which
 * finalize-cjs.mjs renames to dist/*.cjs (+ .d.cts). Kept free of
 * import.meta so the same core compiles both entries.
 */
import * as path from "node:path";
import { createApi, resolveDataDir } from "./core.js";

const api = createApi((explicit?: string) =>
  resolveDataDir(path.join(__dirname, "index.cjs"), explicit));

export const { artifactsPath, manifest, loadArtifact, artifactBytes, verify, locales, calendar, rbnf, pluralRules, listPatterns, numberSymbols } = api;

export { CldrDataError } from "./core.js";
export type { Seal, CldrManifest, DataDir } from "./core.js";
// The verified on-demand HTTP loader (rhoella-cldr/fetch carries no
// Node-only imports — import it directly in browser bundles).
export { remote, RemoteCldr } from "./fetch.js";
export type { BakedSeal, FetchLike, FetchResponse, RemoteCldrApi, RemoteManifest, RemoteOptions } from "./fetch.js";
