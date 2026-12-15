/**
 * rhoella-cldr — the sealed CLDR data package for the rhoella fleet
 * (TypeScript leg). Core loader: every artifact read is lazy and
 * checksum-verified against data/manifest.json (the seal: sha256 per
 * artifact + the pinned unicode-org/cldr-json release). Pure data
 * access — no business logic: rule evaluation, list composition and
 * locale fallback live in the engine (rhoella-ts); this module serves
 * verified bytes and parsed artifacts, by exact key.
 *
 * This module has no module-system-specific anchors (no import.meta,
 * no __dirname) so it compiles to both the ESM and the CJS entry;
 * the entries bind it to the installed package's data/ directory.
 */
import { createHash } from "node:crypto";
import * as fs from "node:fs";
import * as path from "node:path";

/**
 * Raised for every way the sealed package can fail to serve: no data
 * source resolved, a missing manifest, an artifact outside the
 * manifest, a checksum or byte-size mismatch. The message names the
 * artifact and the remedy — wrong locale data must fail loudly, never
 * silently serve.
 */
export class CldrDataError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "CldrDataError";
  }
}

/** One manifest entry: the artifact's sha256 and byte size. */
export interface Seal {
  sha256: string;
  bytes: number;
}

/** data/manifest.json — the seal: the release pin, the locale set and the per-artifact seals. */
export interface CldrManifest {
  cldr_release: string;
  locales: string[];
  artifacts: Record<string, Seal>;
}

/** The explicit-directory option every accessor accepts. */
export interface DataDir {
  /** The sealed package directory (manifest.json + artifacts — the same layout RHOELLA_CLDR_DATA points at). */
  dir?: string;
}

/**
 * The data directory an accessor call resolves to, in the fixed order:
 * the explicit `dir`, the `RHOELLA_CLDR_DATA` environment variable,
 * then the installed package's own data/ — discovered by walking up
 * from `fromFile` (the entry module's compiled location) to the nearest
 * ancestor carrying a data/manifest.json. When nothing resolves, the
 * installed-package layout path is returned anyway: like the Ruby
 * leg's `Rhoella::Cldr::Data::PATH`, the path never throws — the
 * verification on load does.
 */
export function resolveDataDir(fromFile: string, explicit?: string): string {
  if (explicit) return explicit;
  const env = process.env.RHOELLA_CLDR_DATA;
  if (env) return env;
  let dir = path.dirname(fromFile);
  for (let hops = 0; hops < 6; hops += 1) {
    const candidate = path.join(dir, "data");
    if (fs.existsSync(path.join(candidate, "manifest.json"))) return candidate;
    const parent = path.dirname(dir);
    if (parent === dir) break;
    dir = parent;
  }
  return path.join(path.dirname(fromFile), "..", "data");
}

/**
 * A source that exists but does not carry the seal is broken — loud
 * CldrDataError naming it, never a silent substitution of other data.
 */
export function assertPackage(dir: string): void {
  if (!fs.existsSync(path.join(dir, "manifest.json"))) {
    throw new CldrDataError(
      `the CLDR data path ${JSON.stringify(dir)} carries no manifest.json — not a sealed package ` +
        "(point the loader at the package directory, or reinstall the rhoella-cldr package)",
    );
  }
}

const manifests = new Map<string, CldrManifest>();

/** The parsed manifest (the seal) for a package directory. */
export function manifest(dir: string): CldrManifest {
  assertPackage(dir);
  let parsed = manifests.get(dir);
  if (!parsed) {
    parsed = JSON.parse(fs.readFileSync(path.join(dir, "manifest.json"), "utf-8")) as CldrManifest;
    manifests.set(dir, parsed);
  }
  return parsed;
}

/** Raw artifact bytes, seal-verified: manifest membership, sha256 and byte size. */
export function artifactBytes(dir: string, name: string): Buffer {
  const entry = manifest(dir).artifacts[name];
  if (!entry) {
    throw new CldrDataError(`artifact ${JSON.stringify(name)} is not in the package manifest`);
  }
  const bytes = fs.readFileSync(path.join(dir, ...name.split("/")));
  const actual = createHash("sha256").update(bytes).digest("hex");
  if (actual !== entry.sha256) {
    throw new CldrDataError(
      `checksum mismatch for ${JSON.stringify(name)}: expected ${entry.sha256}, got ${actual} — ` +
        "the sealed package was modified; restore it from the rhoella-cldr release",
    );
  }
  if (bytes.length !== entry.bytes) {
    throw new CldrDataError(
      `byte size mismatch for ${JSON.stringify(name)}: manifest ${entry.bytes}, got ${bytes.length}`,
    );
  }
  return bytes;
}

const parsed = new Map<string, Map<string, unknown>>();

/** The parsed artifact for an exact manifest key, seal-verified and cached per directory. */
export function loadArtifact(dir: string, name: string): unknown {
  let cache = parsed.get(dir);
  if (!cache) {
    cache = new Map();
    parsed.set(dir, cache);
  }
  let value = cache.get(name);
  if (value === undefined) {
    value = JSON.parse(artifactBytes(dir, name).toString("utf-8"));
    cache.set(name, value);
  }
  return value;
}

/** Verify every artifact in the seal (the CI gate shape); returns the artifact count. */
export function verify(dir: string): number {
  const seal = manifest(dir);
  for (const name of Object.keys(seal.artifacts)) artifactBytes(dir, name);
  return Object.keys(seal.artifacts).length;
}

/** The locale set the package carries. */
export function locales(dir: string): string[] {
  return manifest(dir).locales;
}

function has(dir: string, name: string): boolean {
  return Boolean(manifest(dir).artifacts[name]);
}

/** The calendar artifact for a locale (exact key): the symbol tables of the gregorian and sixteen non-gregorian CLDR calendars, or null when absent. */
export function calendar(dir: string, locale: string): unknown | null {
  const name = `calendars/${locale}.json`;
  return has(dir, name) ? loadArtifact(dir, name) : null;
}

/** The RBNF artifact for a locale (exact key: roles + rule groups), or null when absent. */
export function rbnf(dir: string, locale: string): unknown | null {
  const name = `rbnf/${locale}.json`;
  return has(dir, name) ? loadArtifact(dir, name) : null;
}

/** The whole plural-rules artifact (per-locale cardinal + ordinal rule strings, CLDR evaluation order). */
export function pluralRules(dir: string): unknown {
  return loadArtifact(dir, "plural-rules.json");
}

/** The whole list-patterns artifact (per-locale listPattern standard/or/unit types). */
export function listPatterns(dir: string): unknown {
  return loadArtifact(dir, "list-patterns.json");
}

/**
 * The whole number-symbols artifact (rhoella-cldr#1): per locale the
 * latn symbol set (decimal, group, plusSign, minusSign, percentSign),
 * the locale's DEFAULT numbering-system id, minimumGroupingDigits and
 * the standard decimal format pattern.
 */
export function numberSymbols(dir: string): unknown {
  return loadArtifact(dir, "number-symbols.json");
}

/**
 * Binds the core to an entry's data-directory resolver: the entry
 * supplies the anchor (its compiled module location), and gets back
 * the public accessor API whose every method accepts the explicit
 * `dir` override.
 */
export function createApi(resolver: (explicit?: string) => string) {
  return {
    artifactsPath: (opts?: DataDir): string => resolver(opts?.dir),
    manifest: (opts?: DataDir): CldrManifest => manifest(resolver(opts?.dir)),
    loadArtifact: (name: string, opts?: DataDir): unknown => loadArtifact(resolver(opts?.dir), name),
    artifactBytes: (name: string, opts?: DataDir): Buffer => artifactBytes(resolver(opts?.dir), name),
    verify: (opts?: DataDir): number => verify(resolver(opts?.dir)),
    locales: (opts?: DataDir): string[] => locales(resolver(opts?.dir)),
    calendar: (locale: string, opts?: DataDir): unknown | null => calendar(resolver(opts?.dir), locale),
    rbnf: (locale: string, opts?: DataDir): unknown | null => rbnf(resolver(opts?.dir), locale),
    pluralRules: (opts?: DataDir): unknown => pluralRules(resolver(opts?.dir)),
    listPatterns: (opts?: DataDir): unknown => listPatterns(resolver(opts?.dir)),
    numberSymbols: (opts?: DataDir): unknown => numberSymbols(resolver(opts?.dir)),
  };
}

export type CldrDataApi = ReturnType<typeof createApi>;
