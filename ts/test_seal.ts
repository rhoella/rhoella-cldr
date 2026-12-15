/**
 * The seal tests for the TypeScript leg (node:test): verification
 * passes against the real data/ tree, a tampered byte raises the named
 * error naming the artifact, and the disk inventory matches the
 * manifest. Run from the repository root:
 *
 *   npm test   # node --import tsx --test ts/test_seal.ts
 */
import assert from "node:assert";
import { spawnSync } from "node:child_process";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { test } from "node:test";
import {
  CldrDataError,
  artifactsPath,
  calendar,
  listPatterns,
  loadArtifact,
  locales,
  manifest,
  numberSymbols,
  pluralRules,
  rbnf,
  verify,
} from "./src/index.js";

const REPO_ROOT = path.resolve(import.meta.dirname ?? ".", "..");

/** Local test types: the accessors return the parsed artifacts untyped (pure data), the pins narrow them. */
interface CalendarArtifact {
  locale: string;
  gregorian?: { months?: { format?: { wide?: Record<string, string> } } };
  buddhist?: { months?: { format?: { wide?: Record<string, string> } } };
  hebrew?: { months?: { format?: { wide?: Record<string, string> } } };
  japanese?: { eras?: { abbreviated?: Record<string, string> } };
}
interface RbnfArtifact {
  roles?: Record<string, string>;
}
interface PluralRulesArtifact {
  cardinal?: Record<string, Record<string, string>>;
}
interface ListPatternsArtifact {
  locales?: Record<string, { types?: Record<string, Record<string, string>> }>;
}
interface NumberSymbolsArtifact {
  locales?: Record<string, {
    symbols?: Record<string, string>;
    minimum_grouping_digits?: string;
    decimal_pattern?: string;
    inherited_from?: string;
  }>;
}

test("artifactsPath resolves to the real sealed package directory", () => {
  const dir = artifactsPath();
  assert.ok(fs.existsSync(path.join(dir, "manifest.json")), `no manifest at ${dir}`);
  assert.strictEqual(path.basename(dir), "data");
});

test("seal verification passes: every manifest artifact loads and verifies", () => {
  const seal = manifest();
  const count = verify();
  assert.strictEqual(count, Object.keys(seal.artifacts).length);
  // The baked release and locale set are present.
  assert.strictEqual(seal.cldr_release, "49.0.0");
  assert.strictEqual(seal.locales.length, 96);
  assert.ok(seal.locales.includes("en") && seal.locales.includes("zh-Hant"));
  // The plurimath migration set (rhoella-cldr#1) is baked.
  for (const locale of ["sr-Cyrl-ME", "en-001", "en-IN", "en-US", "es-419", "pt-PT", "fr-CH"]) {
    assert.ok(seal.locales.includes(locale), `consumer locale ${locale} not baked`);
  }
  assert.deepStrictEqual(locales(), seal.locales);
});

test("the disk inventory matches the manifest exactly", () => {
  const dir = artifactsPath();
  const seal = manifest();
  const onDisk: string[] = [];
  const walk = (root: string): void => {
    for (const entry of fs.readdirSync(root, { withFileTypes: true })) {
      const full = path.join(root, entry.name);
      if (entry.isDirectory()) walk(full);
      else if (entry.name.endsWith(".json")) onDisk.push(path.relative(dir, full));
    }
  };
  walk(dir);
  const manifested = Object.keys(seal.artifacts);
  assert.deepStrictEqual(onDisk.filter((f) => f !== "manifest.json").sort(), manifested.sort());
  // Every baked locale carries its calendar artifact; rbnf is optional
  // per locale (CLDR 49 lacks it for bo, eu, gl, nb, xh, zu —
  // SPELLOUT fails loudly there).
  for (const locale of seal.locales) {
    assert.ok(manifested.includes(`calendars/${locale}.json`), `no calendar for ${locale}`);
  }
});

test("the exact-key accessors serve verified, parsed artifacts", () => {
  const en = calendar("en") as CalendarArtifact | null;
  assert.strictEqual(en?.gregorian?.months?.format?.wide?.[1], "January");
  assert.strictEqual(en?.buddhist?.months?.format?.wide?.[1], "January");
  assert.strictEqual(en?.hebrew?.months?.format?.wide?.[1], "Tishri");
  assert.strictEqual(en?.japanese?.eras?.abbreviated?.[236], "Reiwa");
  const rbnfEn = rbnf("en") as RbnfArtifact | null;
  assert.strictEqual(rbnfEn?.roles?.cardinal, "SpelloutRules/spellout-cardinal");
  const rules = pluralRules() as PluralRulesArtifact;
  assert.strictEqual(rules.cardinal?.en?.one, "i = 1 and v = 0");
  const lists = listPatterns() as ListPatternsArtifact;
  assert.strictEqual(lists.locales?.en?.types?.standard?.end, "{0}, and {1}");
  const loaded = loadArtifact("calendars/ja.json") as CalendarArtifact;
  assert.strictEqual(loaded.locale, "ja");
});

test("the number-symbols accessor serves the sealed symbol set (rhoella-cldr#1)", () => {
  const symbols = numberSymbols() as NumberSymbolsArtifact;
  assert.strictEqual(symbols.locales?.en?.symbols?.decimal, ".");
  assert.strictEqual(symbols.locales?.en?.symbols?.group, ",");
  assert.strictEqual(symbols.locales?.en?.minimum_grouping_digits, "1");
  assert.strictEqual(symbols.locales?.en?.decimal_pattern, "#,##0.###");
  // de: comma decimal, dot group; de-CH: ASCII apostrophe group (the CLDR 49 value).
  assert.strictEqual(symbols.locales?.de?.symbols?.decimal, ",");
  assert.strictEqual(symbols.locales?.["de-CH"]?.symbols?.group, "'");
  // en-US is baked from its parent (CLDR's en IS US English).
  assert.strictEqual(symbols.locales?.["en-US"]?.symbols?.decimal, ".");
  assert.strictEqual(symbols.locales?.["en-US"]?.inherited_from, "en");
  // One record per baked locale.
  assert.strictEqual(Object.keys(symbols.locales ?? {}).length, 96);
});

test("an artifact outside the manifest raises the named error", () => {
  assert.throws(() => loadArtifact("calendars/xx.json"), (err) => {
    assert.ok(err instanceof CldrDataError, `expected CldrDataError, got ${err?.constructor?.name}`);
    assert.match(err.message, /calendars\/xx\.json/);
    assert.match(err.message, /not in the package manifest/);
    return true;
  });
  assert.strictEqual(calendar("xx"), null);
  assert.strictEqual(rbnf("xx"), null);
});

test("a tampered byte raises the named checksum error naming the artifact", () => {
  const scratch = fs.mkdtempSync(path.join(os.tmpdir(), "rhoella-cldr-tamper-"));
  try {
    fs.cpSync(artifactsPath(), scratch, { recursive: true });
    const victim = path.join(scratch, "calendars", "en.json");
    const bytes = fs.readFileSync(victim);
    bytes[20] = bytes[20] ^ 0x01; // flip one bit: same length, different seal
    fs.writeFileSync(victim, bytes);
    // The explicit dir override serves the tampered copy; verification must fail loudly.
    assert.throws(() => verify({ dir: scratch }), (err) => {
      assert.ok(err instanceof CldrDataError, `expected CldrDataError, got ${err?.constructor?.name}`);
      assert.match(err.message, /calendars\/en\.json/);
      assert.match(err.message, /checksum mismatch/);
      return true;
    });
    // And the un-tampered tree still verifies (the caches are per directory).
    assert.strictEqual(verify(), Object.keys(manifest().artifacts).length);
  } finally {
    fs.rmSync(scratch, { recursive: true, force: true });
  }
});

test("a directory without a manifest is broken, loudly", () => {
  const scratch = fs.mkdtempSync(path.join(os.tmpdir(), "rhoella-cldr-broken-"));
  try {
    assert.throws(() => manifest({ dir: scratch }), (err) => {
      assert.ok(err instanceof CldrDataError);
      assert.match(err.message, /carries no manifest\.json/);
      return true;
    });
  } finally {
    fs.rmSync(scratch, { recursive: true, force: true });
  }
});

test("the RHOELLA_CLDR_DATA environment override resolves", () => {
  const result = spawnSync(
    process.execPath,
    ["--import", "tsx", "--test", path.join(REPO_ROOT, "ts", "test_env_override.ts")],
    { env: { ...process.env, RHOELLA_CLDR_DATA: artifactsPath() }, encoding: "utf-8", cwd: REPO_ROOT },
  );
  assert.strictEqual(result.status, 0, `override test failed:\n${result.stdout}\n${result.stderr}`);
});
