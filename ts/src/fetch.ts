/**
 * rhoella-cldr — the verified on-demand HTTP loader (TypeScript leg).
 *
 * Fetches manifest.json (the seal) once, then only the artifacts a call
 * needs — every artifact is verified against the manifest's sha256 and
 * byte size BEFORE it is parsed or served, and a mismatch raises
 * CldrDataError naming the artifact. Verified artifacts are cached per
 * loader instance (the seal is immutable). Lazy per locale:
 * `calendar("en")` fetches only `calendars/en.json`.
 *
 * This module carries no Node-only imports: it uses the global `fetch`
 * (browsers, Node 18+) and WebCrypto `crypto.subtle` SHA-256 (browsers,
 * Node 19+), falling back to node:crypto only when crypto.subtle is
 * absent. Import it as `rhoella-cldr/fetch` in browser bundles; the main
 * entry re-exports it for Node.
 *
 *   import { remote } from "rhoella-cldr/fetch";
 *   const cldr = remote("https://cdn.example/cldr/0.2.50");
 *   const en = await cldr.calendar("en"); // fetches only calendars/en.json
 *
 * The manifest is the trust root (it carries no self-seal). Pin it with
 * `manifestSha256` (an out-of-band digest) when the base URL is not
 * version-pinned.
 */
import { CldrDataError } from "./errors.js";

export { CldrDataError } from "./errors.js";

/** One manifest entry: the artifact's sha256 and byte size. */
export interface Seal {
  sha256: string;
  bytes: number;
}

/** One baked-binary manifest entry (sealed beside its JSON source). */
export interface BakedSeal extends Seal {
  source: string;
  format: string;
}

/** manifest.json — the seal: the release pin, the locale set and the per-artifact seals. */
export interface RemoteManifest {
  cldr_release: string;
  locales: string[];
  artifacts: Record<string, Seal>;
  baked?: Record<string, BakedSeal>;
}

/** The part of the Fetch API response the loader reads (a real Response satisfies it). */
export interface FetchResponse {
  ok: boolean;
  status: number;
  statusText?: string;
  arrayBuffer(): Promise<ArrayBuffer>;
}

/** A fetch-compatible function: globalThis.fetch by default; inject a fake in tests. */
export type FetchLike = (url: string) => Promise<FetchResponse>;

/** Options for remote(): all optional — the defaults use the platform globals. */
export interface RemoteOptions {
  /** The fetch implementation (default: globalThis.fetch). */
  fetch?: FetchLike;
  /** Pin the manifest bytes to this sha256 hex digest (the out-of-band trust anchor). */
  manifestSha256?: string;
  /** Override the SHA-256 helper (default: WebCrypto crypto.subtle, node:crypto fallback). */
  sha256?: (bytes: Uint8Array) => Promise<string>;
}

/** The verified remote package API — the async mirror of the offline accessors. */
export interface RemoteCldrApi {
  /** The parsed manifest (the seal), fetched once. */
  manifest(): Promise<RemoteManifest>;
  /** The locale set the remote package carries. */
  locales(): Promise<string[]>;
  /** Raw artifact bytes, fetched on demand and seal-verified before being served. */
  artifactBytes(name: string): Promise<Uint8Array>;
  /** The parsed artifact for an exact manifest key, seal-verified before parsing. */
  loadArtifact(name: string): Promise<unknown>;
  /** Fetch and verify every artifact in the seal; returns the artifact count. */
  verify(): Promise<number>;
  /** The calendar artifact for a locale (exact key), or null when absent (not fetched). */
  calendar(locale: string): Promise<unknown | null>;
  /** The RBNF artifact for a locale (exact key), or null when absent (not fetched). */
  rbnf(locale: string): Promise<unknown | null>;
  /** The whole plural-rules artifact. */
  pluralRules(): Promise<unknown>;
  /** The whole list-patterns artifact. */
  listPatterns(): Promise<unknown>;
  /** The whole number-symbols artifact. */
  numberSymbols(): Promise<unknown>;
}

/** A structural view of WebCrypto's SubtleCrypto (no DOM lib needed). */
interface SubtleLike {
  digest(algorithm: string, data: Uint8Array): Promise<ArrayBuffer>;
}

function toHex(bytes: Uint8Array): string {
  let out = "";
  for (const byte of bytes) out += byte.toString(16).padStart(2, "0");
  return out;
}

/** SHA-256 hex digest: WebCrypto when available (browsers, Node 19+), node:crypto otherwise. */
async function defaultSha256(bytes: Uint8Array): Promise<string> {
  const subtle = (globalThis as unknown as { crypto?: { subtle?: SubtleLike } }).crypto?.subtle;
  if (subtle) {
    return toHex(new Uint8Array(await subtle.digest("SHA-256", bytes)));
  }
  const nodeCrypto = await import("node:crypto");
  return nodeCrypto.createHash("sha256").update(bytes).digest("hex");
}

function defaultFetch(url: string): Promise<FetchResponse> {
  const fetchFn = (globalThis as unknown as { fetch?: (input: string) => Promise<FetchResponse> }).fetch;
  if (!fetchFn) {
    return Promise.reject(
      new CldrDataError(
        "no fetch implementation available — rhoella-cldr/fetch needs globalThis.fetch or an injected options.fetch",
      ),
    );
  }
  return fetchFn(url);
}

function joinUrl(baseUrl: string, name: string): string {
  const encoded = name
    .split("/")
    .map((segment) => encodeURIComponent(segment))
    .join("/");
  return `${baseUrl.replace(/\/+$/, "")}/${encoded}`;
}

function errorText(err: unknown): string {
  return err instanceof Error ? err.message : String(err);
}

/**
 * The verified on-demand HTTP loader for a sealed package served at a
 * base URL (manifest.json and the artifacts beside it).
 */
export class RemoteCldr implements RemoteCldrApi {
  private readonly baseUrl: string;
  private readonly doFetch: FetchLike;
  private readonly manifestSha256?: string;
  private readonly hash: (bytes: Uint8Array) => Promise<string>;
  private manifestValue?: RemoteManifest;
  private manifestPromise?: Promise<RemoteManifest>;
  private readonly bytes = new Map<string, Uint8Array>();
  private readonly parsed = new Map<string, unknown>();

  constructor(baseUrl: string, options: RemoteOptions = {}) {
    if (!baseUrl) throw new CldrDataError("remote(): baseUrl must not be empty");
    this.baseUrl = baseUrl;
    this.doFetch = options.fetch ?? defaultFetch;
    this.manifestSha256 = options.manifestSha256;
    this.hash = options.sha256 ?? defaultSha256;
  }

  private async get(name: string): Promise<Uint8Array> {
    const url = joinUrl(this.baseUrl, name);
    let response: FetchResponse;
    try {
      response = await this.doFetch(url);
    } catch (err) {
      if (err instanceof CldrDataError) throw err;
      throw new CldrDataError(`failed to fetch ${url}: ${errorText(err)}`);
    }
    if (!response.ok) {
      const statusText = response.statusText ? ` ${response.statusText}` : "";
      throw new CldrDataError(`failed to fetch ${url}: HTTP ${response.status}${statusText}`);
    }
    return new Uint8Array(await response.arrayBuffer());
  }

  async manifest(): Promise<RemoteManifest> {
    if (this.manifestValue) return this.manifestValue;
    if (!this.manifestPromise) {
      this.manifestPromise = this.loadManifest();
      this.manifestPromise.catch(() => {
        this.manifestPromise = undefined;
      });
    }
    return this.manifestPromise;
  }

  private async loadManifest(): Promise<RemoteManifest> {
    const raw = await this.get("manifest.json");
    if (this.manifestSha256 !== undefined) {
      const actual = await this.hash(raw);
      if (actual !== this.manifestSha256) {
        throw new CldrDataError(
          `manifest checksum mismatch: expected ${this.manifestSha256}, got ${actual} — ` +
            "refusing to trust the fetched manifest",
        );
      }
    }
    let parsed: RemoteManifest;
    try {
      parsed = JSON.parse(new TextDecoder().decode(raw)) as RemoteManifest;
    } catch (err) {
      throw new CldrDataError(`manifest.json is malformed JSON: ${errorText(err)}`);
    }
    if (
      !parsed ||
      typeof parsed !== "object" ||
      typeof parsed.artifacts !== "object" ||
      parsed.artifacts === null ||
      !Array.isArray(parsed.locales)
    ) {
      throw new CldrDataError("manifest.json carries no artifacts map/locales — not a sealed package manifest");
    }
    this.manifestValue = parsed;
    return parsed;
  }

  async locales(): Promise<string[]> {
    return (await this.manifest()).locales;
  }

  async artifactBytes(name: string): Promise<Uint8Array> {
    const cached = this.bytes.get(name);
    if (cached) return cached;
    const seal = (await this.manifest()).artifacts[name];
    if (!seal) {
      throw new CldrDataError(`artifact ${JSON.stringify(name)} is not in the package manifest`);
    }
    const raw = await this.get(name);
    const actual = await this.hash(raw);
    if (actual !== seal.sha256) {
      throw new CldrDataError(
        `checksum mismatch for ${JSON.stringify(name)}: expected ${seal.sha256}, got ${actual} — ` +
          "the fetched artifact does not match the manifest seal; refusing to serve it",
      );
    }
    if (raw.length !== seal.bytes) {
      throw new CldrDataError(`byte size mismatch for ${JSON.stringify(name)}: manifest ${seal.bytes}, got ${raw.length}`);
    }
    this.bytes.set(name, raw);
    return raw;
  }

  async loadArtifact(name: string): Promise<unknown> {
    if (this.parsed.has(name)) return this.parsed.get(name);
    const raw = await this.artifactBytes(name);
    let value: unknown;
    try {
      value = JSON.parse(new TextDecoder().decode(raw));
    } catch (err) {
      throw new CldrDataError(`artifact ${JSON.stringify(name)} is malformed JSON: ${errorText(err)}`);
    }
    this.parsed.set(name, value);
    return value;
  }

  async verify(): Promise<number> {
    const seal = await this.manifest();
    const names = Object.keys(seal.artifacts);
    for (const name of names) await this.artifactBytes(name);
    return names.length;
  }

  private async has(name: string): Promise<boolean> {
    return Boolean((await this.manifest()).artifacts[name]);
  }

  async calendar(locale: string): Promise<unknown | null> {
    const name = `calendars/${locale}.json`;
    return (await this.has(name)) ? this.loadArtifact(name) : null;
  }

  async rbnf(locale: string): Promise<unknown | null> {
    const name = `rbnf/${locale}.json`;
    return (await this.has(name)) ? this.loadArtifact(name) : null;
  }

  async pluralRules(): Promise<unknown> {
    return this.loadArtifact("plural-rules.json");
  }

  async listPatterns(): Promise<unknown> {
    return this.loadArtifact("list-patterns.json");
  }

  async numberSymbols(): Promise<unknown> {
    return this.loadArtifact("number-symbols.json");
  }
}

/** Create a verified on-demand HTTP loader for the sealed package served at baseUrl. */
export function remote(baseUrl: string, options: RemoteOptions = {}): RemoteCldr {
  return new RemoteCldr(baseUrl, options);
}
