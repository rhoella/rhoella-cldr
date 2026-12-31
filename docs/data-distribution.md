# Data distribution

The sealed package is 1,318 JSON artifacts (86.8 MB) plus 727 baked
binaries (83.8 MB) — 170.6 MB in all, 167 MiB on disk. Most hosts need a
handful of locales. This page is the decision tree for getting CLDR data
to a consumer, the packaging decision taken in
[rhoella/rhoella-cldr#169](https://github.com/rhoella/rhoella-cldr/issues/169),
and how to use the two tools that decision ships: the **subset package
builder** and the **verified on-demand HTTP loaders**.

## Decision tree

```
Do you need the CLDR data for most locales, available offline,
with nothing to configure at runtime?
├─ yes ──► A. FULL PACKAGE (unchanged)
│          install rhoella-cldr (gem / npm / PyPI / crate); the loaders
│          resolve data/ (or RHOELLA_CLDR_DATA / an explicit directory).
│
└─ no: only some locales, or only while online
   │
   ├─ Do you know the locales (and families) when you build/ship the
   │  artifact (container image, static site assets, offline bundle)?
   │  ├─ yes ──► B. SUBSET PACKAGE
   │  │          ruby tools/subset_package.rb --out DIR --locales en,ja [--families ...]
   │  │          ship DIR; point the offline loaders at it
   │  │          (RHOELLA_CLDR_DATA=DIR, the explicit dir argument, or a
   │  │          versioned static host URL for C below).
   │  │
   │  └─ no: the locale set is decided at runtime
   │     └────► C. VERIFIED ON-DEMAND HTTP FETCH
   │              serve DIR (or the full data/) from a static host;
   │              the loader fetches manifest.json once, then only the
   │              artifacts a call needs, verifying each sha256 + byte
   │              size against the manifest BEFORE parsing or serving it.
   └─
```

| | A. Full package | B. Subset package | C. On-demand HTTP fetch |
|---|---|---|---|
| What ships | every locale/family (170.6 MB) | the chosen locales/families only | nothing — a URL to a full or subset package |
| Offline | yes | yes | no (needs the host) |
| Seals | manifest sha256 per artifact, verified on every read | the same seals, verbatim | the same seals, verified on every fetch before parsing |
| Wired by | install the package | `RHOELLA_CLDR_DATA=DIR` / explicit dir | `remote(baseUrl)` / `RemotePackage(base_url)` / `Rhoella::Cldr::Remote.new(base_url)` |
| Runtime code | unchanged | unchanged (a subset is a sealed package) | the loader shipped in each wrapper (this release) |

## The packaging decision (rhoella-cldr#169)

Shipped in 0.2.50:

- **B. Subset package builder** — `tools/subset_package.rb`, verified
  and deterministic; the subset is a complete sealed package the
  existing offline loaders read unchanged.
- **C. Verified on-demand HTTP loaders** — TypeScript/JavaScript
  (`rhoella-cldr/fetch`, Node and browser), Python
  (`rhoella_cldr.RemotePackage` / `remote`), Ruby
  (`Rhoella::Cldr::Remote`), and the Rust in-memory seam
  (`parse_manifest` + `verify_artifact`).

**Explicitly deferred to the owner decision:** per-locale or per-region
*registry* package splits — npm scoped packages, PyPI extras, gem
variants, crate features, or separate per-locale packages on each
registry. No such packages are published: the subset builder plus the
on-demand loaders cover the "only a few locales" need without
multiplying registry entries, release jobs and version pins by the
locale count. If per-locale registry packages are wanted later, the
subset manifest and the loaders here are the substrate they would build
on.

## B. The subset builder

```
ruby tools/subset_package.rb --src data --out DIR --locales en,ja[,zh-Hant] [--families a,b]
ruby tools/subset_package.rb --list-families [--src data]
```

- `--src` defaults to the repository's `data/` (any sealed package
  directory works, e.g. a previously built subset).
- `--out` must not exist or must be empty; the tool never deletes
  files, and refuses the source package directory (or anything inside
  it) as `--out`.
- `--locales` takes comma-separated locale codes from the source
  manifest's `locales` list. Unknown locales are refused loudly
  (exit 1, naming them). The subset manifest records the chosen locales
  in the source manifest's order, whatever order they were typed in.
- `--families` takes comma-separated family names; default: all.
  `--list-families` prints them, one per line. Unknown families are
  refused loudly.

### Selection

| artifact | family | included when |
|---|---|---|
| root-level `plural-rules.json`, `number-symbols.json`, `subdivision-names.json`, ... (36 singletons) | the basename without `.json` | its family is chosen — the whole file (the singletons carry every locale) |
| `<family>/<locale>.json` — `annotations`, `annotations-derived`, `calendars`, `collation`, `currencies`, `date-fields`, `date-formats`, `date-intervals`, `delimiters`, `display-names`, `person-names`, `rbnf`, `time-zones`, `units` | the directory | `<locale>` is chosen |
| `<family>/<locale>-u-....json` (e.g. `collation/de-u-co-phonebk.json`) | the directory | the variant's base locale is chosen (`de-u-co-phonebk` rides with `de`) |
| `<family>/manifest.json` (the family index), `collation/root.json` (the locale-independent UCA root) | the directory | the family is chosen |
| a baked binary in the manifest's `baked` map — `<family>/<locale>.bin`, `collation/root.bin`, `subdivision-names.bin` | — | its `source` artifact is included |
| `delta.json` | — | never (it is the full package's release delta) |

The subset's `manifest.json` carries exactly four keys —
`cldr_release`, `locales`, `artifacts`, `baked`:

- `locales` — the chosen locales, in the source manifest's order;
- `artifacts` and `baked` — the source manifest's seal entries **copied
  verbatim** (sha256, bytes, and for baked: source + format),
  sorted by path;
- byte-deterministic: the same arguments produce a byte-identical
  directory tree.

Family indexes (`<family>/manifest.json`) and the collation root keep
their full-package bytes (identical to the full package — cacheable,
sealed); the subset's own top-level `manifest.json` is the
authoritative inventory.

### Verification and summary

After writing, the builder runs the package gate,
`tools/verify_cldr.rb DIR` — the same script CI runs on `data/` — which
checks the seal (every artifact's sha256 and byte size), the inventory
(the disk matches the manifest exactly), the baked binaries (seal, size,
source membership, format magic), and the JSON Schemas (every artifact
against its family schema). A failed verification exits 1 and leaves
the output for inspection.

`ruby tools/verify_cldr.rb DIR` can be run by hand on any subset. On a
subset directory the full-package coherence invariants — every family
present, the exact RBNF-absent locale set, every family schema
referenced — are applied within the families the subset carries: a
family's artifacts must cover exactly the subset's locales, a carried
root singleton (`number-symbols.json`) must cover the subset's locales,
and `rbnf` may be absent only for the locales CLDR has no RBNF data for
(`bo`, `eu`, `gl`, `nb`, `xh`, `zu`).

### Measured sizes (CLDR 49.1.0, all families)

| locales | artifacts | JSON bytes | baked | baked bytes | total |
|---|---|---|---|---|---|
| all 96 (full package) | 1,318 | 86,765,463 | 727 | 83,839,615 | 170.6 MB |
| `en` | 62 | 6,730,306 | 10 | 3,684,035 | 10.4 MB |
| `en,ja` | 76 | 7,800,451 | 18 | 4,570,949 | 12.4 MB |
| `en,ja,zh,zh-Hant` | 104 | 14,297,024 | 34 | 6,075,440 | 20.4 MB |

The large locale-independent root singletons (the UCA root, the
subdivision names, the plural/list/number tables) are part of every
all-families subset; narrowing `--families` (e.g.
`--families calendars,rbnf,plural-rules`) drops them.

### Using a subset

The subset is a sealed package directory: nothing in the offline loaders
changes.

```bash
RHOELLA_CLDR_DATA=/srv/cldr/en-ja ruby app.rb     # Ruby / Python / TS / Rust consumers
```

or pass the directory explicitly (`Rhoella::Cldr.data_path =`, the
`dir` option of the npm package, `data_path` in Python). A subset built
for the whole package's locale set minus `delta.json` is a valid full
package.

## C. The verified on-demand HTTP loaders

Serve the package directory — the full `data/` or a subset — from any
static HTTP host (object storage, CDN, a web server; version the path:
`https://cdn.example/rhoella-cldr/0.2.50/`). The loaders:

1. fetch `manifest.json` once (the seal);
2. fetch only the artifacts a call needs — `calendar("en")` fetches
   only `calendars/en.json`;
3. verify each artifact's **sha256 and byte size against the manifest
   before it is parsed or served**; a mismatch raises the wrapper's
   data error naming the artifact, and nothing is cached or parsed;
4. cache verified artifacts in memory per loader instance (the seal is
   immutable).

The manifest itself is the trust root (it carries no self-seal). Pin it
with `manifestSha256` / `manifest_sha256` when the base URL is not
version-pinned. The loaders serve the JSON artifacts; the baked `.bin`
binaries are an mmap acceleration for directory packages (they are
optional — the JSON is the source and the fallback).

### TypeScript / JavaScript — `rhoella-cldr/fetch`

`ts/src/fetch.ts` carries no static Node imports: it uses the global
`fetch` and WebCrypto `crypto.subtle` SHA-256 (browsers, Node 19+),
falling back to `node:crypto` only when `crypto.subtle` is absent.
Import the subpath `rhoella-cldr/fetch` in browser bundles; the main
entry re-exports it for Node.

```ts
import { remote } from "rhoella-cldr/fetch"; // or "rhoella-cldr"

const cldr = remote("https://cdn.example/rhoella-cldr/0.2.50", {
  manifestSha256: "<optional out-of-band manifest digest>",
});
const en = await cldr.calendar("en");     // fetches manifest.json + calendars/en.json only
const rules = await cldr.pluralRules();   // fetches manifest.json (cached) + plural-rules.json
await cldr.calendar("xx");                // null — not in the manifest, nothing fetched
await cldr.loadArtifact("units/ja.json"); // any exact manifest key
const count = await cldr.verify();        // fetch + verify every artifact in the seal
```

API: `remote(baseUrl, { fetch?, manifestSha256?, sha256? })` returns a
`RemoteCldr` with async `manifest()`, `locales()`, `artifactBytes(name)`,
`loadArtifact(name)`, `verify()`, `calendar(locale)`, `rbnf(locale)`,
`pluralRules()`, `listPatterns()`, `numberSymbols()`. Errors are
`CldrDataError` (the same class the offline loader throws); `fetch` is
injectable for tests.

### Python — `rhoella_cldr.RemotePackage`

Uses `urllib.request` and `hashlib.sha256` (stdlib only).

```python
from rhoella_cldr import remote

cldr = remote("https://cdn.example/rhoella-cldr/0.2.50")   # optionally manifest_sha256=..., fetch=...
en = cldr.calendar("en")            # fetches manifest.json + calendars/en.json only
rules = cldr.plural_rules()
assert cldr.calendar("xx") is None  # not in the manifest, nothing fetched
count = cldr.verify()
```

API: `remote(base_url, *, fetch=None, manifest_sha256=None)` / class
`RemotePackage` with `manifest()`, `locales()`, `artifact_bytes(name)`,
`load_artifact(name)`, `verify()`, `calendar(locale)`, `rbnf(locale)`,
`plural_rules()`, `list_patterns()`, `number_symbols()`. Errors are
`CldrDataError`; `fetch` is any `(url) -> bytes` callable.

### Ruby — `Rhoella::Cldr::Remote`

Uses `Net::HTTP` and `Digest::SHA256` (stdlib only).

```ruby
require "rhoella/cldr/loader"

remote = Rhoella::Cldr::Remote.new("https://cdn.example/rhoella-cldr/0.2.50")
en = remote.calendar("en")             # fetches manifest.json + calendars/en.json only
rules = remote.plural_rules
remote.calendar("xx")                  # => nil (not in the manifest, nothing fetched)
count = remote.verify
```

API: `Rhoella::Cldr::Remote.new(base_url, http: nil, manifest_sha256: nil)`
with `manifest`, `locales`, `artifact_bytes(name)`, `load_artifact(name)`,
`verify`, `calendar(locale)`, `rbnf(locale)`, `plural_rules`,
`list_patterns`, `number_symbols`. Errors are `Rhoella::Cldr::DataError`;
`http` is any `->(url) { bytes }` callable.

### Rust — the in-memory seam

The crate embeds the package at compile time and carries no network
stack. An on-demand loader in a Rust host fetches `manifest.json` and
the artifacts with its own HTTP client and verifies them through the
two public functions — the same checks the embedded loader applies:

```rust
use rhoella_cldr::{parse_manifest, verify_artifact};

let manifest = parse_manifest(&manifest_bytes)?;               // fetched manifest.json
// fetch only the artifacts the locale needs, then:
let calendar = verify_artifact(&manifest, "calendars/en.json", &bytes)?; // verified + parsed
```

`verify_artifact` refuses a key outside `manifest.artifacts`
(`CldrDataError::UnknownArtifact`), a sha256 mismatch
(`SealMismatch`) or a byte-size mismatch (`SizeMismatch`) — before the
bytes are parsed. A subset package's manifest parses the same way.

## What did not change

- The full package layout, the seals, and every offline loader's
  behaviour are unchanged.
- `tools/verify_cldr.rb` with no argument is still the full-package CI
  gate; with a directory argument it verifies that package (subset or
  full).
- No new runtime dependencies in any leg.
