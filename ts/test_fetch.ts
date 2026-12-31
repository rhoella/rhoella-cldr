/**
 * The verified on-demand HTTP loader tests (rhoella-cldr/fetch,
 * rhoella/rhoella-cldr#169): an injected fetch serves the real data/
 * tree with no network; laziness (only the manifest and the requested
 * artifact are fetched), tamper rejection (a byte flipped in transit ->
 * CldrDataError, never parsed, served or cached), unknown artifacts and
 * locales, HTTP failures, the manifest pin, a subset package manifest,
 * and one end-to-end pass through the real platform fetch + WebCrypto
 * SHA-256 over a loopback HTTP server.
 *
 *   npm test   # node --import tsx --test ts/test_seal.ts ts/test_fetch.ts
 */
import assert from "node:assert";
import { createHash } from "node:crypto";
import * as fs from "node:fs";
import * as http from "node:http";
import * as os from "node:os";
import * as path from "node:path";
import { test } from "node:test";
import { CldrDataError, remote, RemoteCldr } from "./src/index.js";
import { remote as remoteFromFetchEntry } from "./src/fetch.js";

const REPO_ROOT = path.resolve(import.meta.dirname ?? ".", "..");
const DATA = path.join(REPO_ROOT, "data");
const BASE = "https://cldr.example/v0.2.50";
const MANIFEST_BYTES = fs.readFileSync(path.join(DATA, "manifest.json"));
const SEAL = JSON.parse(MANIFEST_BYTES.toString("utf-8")) as {
  cldr_release: string;
  locales: string[];
  artifacts: Record<string, { sha256: string; bytes: number }>;
};

interface CalendarArtifact {
  locale?: string;
  gregorian?: { months?: { format?: { wide?: Record<string, string> } } };
}
interface PluralRulesArtifact {
  cardinal?: Record<string, Record<string, string>>;
}
interface NumberSymbolsArtifact {
  locales?: Record<string, { symbols?: Record<string, string> }>;
}
interface ListPatternsArtifact {
  locales?: Record<string, { types?: Record<string, Record<string, string>> }>;
}

/** A fetch-compatible response built from raw bytes. */
function response(bytes: Uint8Array, status = 200, statusText = "OK") {
  return {
    ok: status >= 200 && status < 300,
    status,
    statusText,
    async arrayBuffer(): Promise<ArrayBuffer> {
      return bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer;
    },
  };
}

/**
 * An HTTP-free fetch: serves `dir` under `base` (records every URL) and
 * lets a test override any artifact's bytes (a tampered transfer).
 */
function localFetch(
  requests: string[],
  options: { dir?: string; base?: string; overrides?: Record<string, Uint8Array>; fail?: Record<string, string> } = {},
) {
  const dir = options.dir ?? DATA;
  const base = options.base ?? BASE;
  const overrides = options.overrides ?? {};
  const fail = options.fail ?? {};
  return async (url: string) => {
    requests.push(url);
    const prefix = `${base}/`;
    if (!url.startsWith(prefix)) return response(new Uint8Array(0), 404, "Not Found");
    const name = decodeURIComponent(url.slice(prefix.length));
    if (fail[name]) throw new Error(fail[name]);
    const original = fs.existsSync(path.join(dir, ...name.split("/")))
      ? fs.readFileSync(path.join(dir, ...name.split("/")))
      : undefined;
    if (!original) return response(new Uint8Array(0), 404, "Not Found");
    const bytes = overrides[name];
    return response(bytes ?? original);
  };
}

function tampered(bytes: Uint8Array, offset = 20): Uint8Array {
  const copy = Uint8Array.from(bytes);
  copy[offset] ^= 0x01;
  return copy;
}

function sha256Hex(bytes: Uint8Array): string {
  return createHash("sha256").update(bytes).digest("hex");
}

test("fetch.ts and errors.ts carry no static node: imports (browser-clean entry)", () => {
  for (const file of ["fetch.ts", "errors.ts"]) {
    const source = fs.readFileSync(path.join(REPO_ROOT, "ts", "src", file), "utf-8");
    assert.ok(!/^import\s.*from\s+["']node:/m.test(source), `${file} statically imports a node: module`);
    assert.ok(!/\brequire\(\s*["']node:/.test(source), `${file} requires a node: module`);
  }
  assert.strictEqual(remoteFromFetchEntry, remote, "the main entry re-exports rhoella-cldr/fetch's remote()");
});

test("remote() is lazy: only the manifest and the requested artifact are fetched", async () => {
  const requests: string[] = [];
  const cldr = remote(BASE, { fetch: localFetch(requests) });
  assert.strictEqual(requests.length, 0, "constructing the loader must not fetch anything");

  const en = (await cldr.calendar("en")) as CalendarArtifact | null;
  assert.strictEqual(en?.gregorian?.months?.format?.wide?.[1], "January");
  assert.deepStrictEqual(requests, [`${BASE}/manifest.json`, `${BASE}/calendars/en.json`]);

  // Verified artifacts are cached per loader instance; an absent locale is null without a request.
  await cldr.calendar("en");
  assert.strictEqual(await cldr.calendar("xx"), null);
  assert.deepStrictEqual(requests, [`${BASE}/manifest.json`, `${BASE}/calendars/en.json`]);

  // Each exact-key accessor fetches only its own artifact.
  await cldr.rbnf("en");
  const rules = (await cldr.pluralRules()) as PluralRulesArtifact;
  assert.strictEqual(rules.cardinal?.en?.one, "i = 1 and v = 0");
  const lists = (await cldr.listPatterns()) as ListPatternsArtifact;
  assert.strictEqual(lists.locales?.en?.types?.standard?.end, "{0}, and {1}");
  const symbols = (await cldr.numberSymbols()) as NumberSymbolsArtifact;
  assert.strictEqual(symbols.locales?.en?.symbols?.decimal, ".");
  assert.deepStrictEqual(requests, [
    `${BASE}/manifest.json`,
    `${BASE}/calendars/en.json`,
    `${BASE}/rbnf/en.json`,
    `${BASE}/plural-rules.json`,
    `${BASE}/list-patterns.json`,
    `${BASE}/number-symbols.json`,
  ]);

  const seal = await cldr.manifest();
  assert.strictEqual(seal.cldr_release, "49.1.0");
  assert.strictEqual((await cldr.locales()).length, 96);
  assert.strictEqual(requests.length, 6, "manifest() and locales() reuse the fetched manifest");
});

test("a tampered artifact is rejected before parsing and never cached", async () => {
  const requests: string[] = [];
  const good = fs.readFileSync(path.join(DATA, "calendars", "en.json"));
  const cldr = remote(BASE, {
    fetch: localFetch(requests, { overrides: { "calendars/en.json": tampered(good) } }),
  });
  const rejected = async (): Promise<void> => {
    await assert.rejects(cldr.calendar("en"), (err: unknown) => {
      assert.ok(err instanceof CldrDataError, `expected CldrDataError, got ${String(err)}`);
      assert.match((err as Error).message, /checksum mismatch for "calendars\/en\.json"/);
      return true;
    });
  };
  await rejected();
  const afterFirst = requests.filter((u) => u.endsWith("/calendars/en.json")).length;
  await rejected();
  assert.strictEqual(requests.filter((u) => u.endsWith("/calendars/en.json")).length, afterFirst + 1,
    "a rejected artifact must be fetched again, never served from a cache");

  // A byte-size mismatch (the sha256 matches, the declared size does not) refuses as loudly.
  const tainted = { ...SEAL, artifacts: { "calendars/en.json": { ...SEAL.artifacts["calendars/en.json"], bytes: 7 } } };
  const badSize = remote(BASE, {
    fetch: async (url: string) => {
      if (url.endsWith("/manifest.json")) return response(new TextEncoder().encode(JSON.stringify(tainted)));
      return response(fs.readFileSync(path.join(DATA, "calendars", "en.json")));
    },
  });
  await assert.rejects(badSize.calendar("en"), (err: unknown) => {
    assert.ok(err instanceof CldrDataError);
    assert.match((err as Error).message, /byte size mismatch for "calendars\/en\.json": manifest 7/);
    return true;
  });
});

test("the manifest pin (manifestSha256) is enforced before the manifest is trusted", async () => {
  const requests: string[] = [];
  const pinned = remote(BASE, {
    fetch: localFetch(requests),
    manifestSha256: sha256Hex(MANIFEST_BYTES),
  });
  assert.ok(((await pinned.calendar("en")) as CalendarArtifact).locale === "en");

  const wrong = remote(BASE, { fetch: localFetch([]), manifestSha256: "0".repeat(64) });
  await assert.rejects(wrong.locales(), (err: unknown) => {
    assert.ok(err instanceof CldrDataError);
    assert.match((err as Error).message, /manifest checksum mismatch: expected 0{64}/);
    return true;
  });
});

test("unknown artifacts, HTTP failures and malformed manifests raise CldrDataError", async () => {
  const requests: string[] = [];
  const cldr = remote(BASE, { fetch: localFetch(requests) });
  await assert.rejects(cldr.loadArtifact("calendars/xx.json"), (err: unknown) => {
    assert.ok(err instanceof CldrDataError);
    assert.match((err as Error).message, /calendars\/xx\.json/);
    assert.match((err as Error).message, /not in the package manifest/);
    return true;
  });
  assert.deepStrictEqual(requests, [`${BASE}/manifest.json`], "an unknown artifact is refused without fetching");

  const unserveable = remote(BASE, {
    fetch: localFetch([], { fail: { "manifest.json": "connection refused" } }),
  });
  await assert.rejects(unserveable.locales(), (err: unknown) => {
    assert.ok(err instanceof CldrDataError);
    assert.match((err as Error).message, /failed to fetch https:\/\/cldr\.example\/v0\.2\.50\/manifest\.json: connection refused/);
    return true;
  });

  const missing = remote("https://cldr.example/nowhere", { fetch: localFetch([]) });
  await assert.rejects(missing.locales(), (err: unknown) => {
    assert.ok(err instanceof CldrDataError);
    assert.match((err as Error).message, /failed to fetch .*HTTP 404/);
    return true;
  });

  const malformed = remote(BASE, {
    fetch: async (url: string) => response(new TextEncoder().encode(url.endsWith("manifest.json") ? "{not json" : "{}")),
  });
  await assert.rejects(malformed.locales(), /manifest\.json is malformed JSON/);

  const shapeless = remote(BASE, {
    fetch: async (url: string) => response(new TextEncoder().encode(url.endsWith("manifest.json") ? "{}" : "{}")),
  });
  await assert.rejects(shapeless.locales(), /not a sealed package manifest/);

  assert.throws(() => remote(""), (err: unknown) => err instanceof CldrDataError && /baseUrl must not be empty/.test((err as Error).message));
  assert.throws(() => new RemoteCldr(""), CldrDataError);
});

test("a subset package manifest (only the chosen locales/families) is served end to end", async () => {
  const scratch = fs.mkdtempSync(path.join(os.tmpdir(), "rhoella-cldr-remote-subset-"));
  try {
    // A minimal subset package shaped like tools/subset_package.rb's output:
    // plural-rules.json + rbnf/en.json + calendars/en.json, locales ["en"], baked {}.
    const artifacts = ["plural-rules.json", "rbnf/en.json", "calendars/en.json"];
    for (const name of artifacts) {
      const dest = path.join(scratch, ...name.split("/"));
      fs.mkdirSync(path.dirname(dest), { recursive: true });
      fs.copyFileSync(path.join(DATA, ...name.split("/")), dest);
    }
    const subsetManifest = {
      cldr_release: SEAL.cldr_release,
      locales: ["en"],
      artifacts: Object.fromEntries(artifacts.map((name) => [name, SEAL.artifacts[name]])),
      baked: {},
    };
    fs.writeFileSync(path.join(scratch, "manifest.json"), JSON.stringify(subsetManifest, null, 2) + "\n");

    const requests: string[] = [];
    const cldr = remote("https://subset.example/", { fetch: localFetch(requests, { dir: scratch, base: "https://subset.example" }) });
    assert.deepStrictEqual(await cldr.locales(), ["en"]);
    assert.strictEqual(((await cldr.calendar("en")) as CalendarArtifact).locale, "en");
    assert.strictEqual(await cldr.calendar("ja"), null, "a locale outside the subset is null, not a fetch");
    const rules = (await cldr.pluralRules()) as PluralRulesArtifact;
    assert.strictEqual(rules.cardinal?.en?.one, "i = 1 and v = 0");
    await cldr.rbnf("en");
    assert.strictEqual(await cldr.verify(), 3);
    assert.deepStrictEqual(requests, [
      "https://subset.example/manifest.json",
      "https://subset.example/calendars/en.json",
      "https://subset.example/plural-rules.json",
      "https://subset.example/rbnf/en.json",
    ]);
  } finally {
    fs.rmSync(scratch, { recursive: true, force: true });
  }
});

test("the platform fetch + WebCrypto SHA-256 verify over a loopback HTTP server", async () => {
  const server = http.createServer((req, res) => {
    const name = decodeURIComponent((req.url ?? "/").replace(/^\/+/, ""));
    if (name.includes("..")) {
      res.writeHead(400).end();
      return;
    }
    const full = path.join(DATA, ...name.split("/"));
    if (!fs.existsSync(full) || !fs.statSync(full).isFile()) {
      res.writeHead(404, { "content-type": "text/plain" }).end("not found");
      return;
    }
    res.writeHead(200, { "content-type": "application/octet-stream" }).end(fs.readFileSync(full));
  });
  await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", resolve));
  try {
    const address = server.address();
    assert.ok(address && typeof address === "object");
    // No injected fetch or sha256: the global fetch and global crypto.subtle are exercised.
    const cldr = remote(`http://127.0.0.1:${address.port}`);
    const en = (await cldr.calendar("en")) as CalendarArtifact | null;
    assert.strictEqual(en?.gregorian?.months?.format?.wide?.[1], "January");
    const rules = (await cldr.pluralRules()) as PluralRulesArtifact;
    assert.strictEqual(rules.cardinal?.en?.one, "i = 1 and v = 0");
    assert.strictEqual((await cldr.manifest()).cldr_release, "49.1.0");
  } finally {
    await new Promise<void>((resolve) => server.close(() => resolve()));
  }
});
