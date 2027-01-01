# The Unicode casing data (SpecialCasing, CaseFolding, simple mappings)

`data/casing.json` carries the Unicode Character Database 18.0.0 case
mapping data the reference's `case_map` (and its Rust, TypeScript and
Python ports) consumes (rhoella/rhoella#495, rhoella/rhoella-cldr#190).

## Provenance

Three UCD 18.0.0 files, sha256- and byte-size-pinned in
`tools/bake_casing.rb` (`SOURCES`) and recorded in the artifact's
`source.files` (URL, sha256, bytes, header date where the file carries
one):

| file | sha256 | bytes |
|---|---|---:|
| `UnicodeData.txt` | `0736451de439ae7baf1425136617da495e09ee5afbe6e394374db7009ea08950` | 2,243,593 |
| `SpecialCasing.txt` | `8538dea57c184f1ef3783885ea79677b10f6efa06423717157e63712f14d1ad2` | 17,422 |
| `CaseFolding.txt` | `a004797658a457bec4dc11683e39f69249ea3b595b752dbea6721c4c9f587b0d` | 88,776 |

Base URL: `https://www.unicode.org/Public/18.0.0/ucd/`. The bake reads
the offline cache (`<CLDR_CACHE>/ucd-18.0.0/`, override with
`UCD_CACHE`); a sha256 mismatch raises.

## Shape

- `simple` — the simple one-to-one mappings from `UnicodeData.txt`
  fields 12 (uppercase), 13 (lowercase) and 14 (titlecase): three
  `U+XXXX` → `U+XXXX` maps, **1,525** upper, **1,508** lower and
  **1,529** title entries, sorted by code point. Only code points whose
  field is non-empty are listed (the rest map to themselves); the 50
  title entries that map to themselves (the titlecase digraph letters,
  e.g. U+01C5) are carried verbatim. Code points with an unconditional
  `SpecialCasing.txt` entry override the simple mapping for the full
  mapping (U+00DF has no simple uppercase — the full uppercase is `SS`).
- `special` — every `SpecialCasing.txt` entry, **120** in Unicode
  18.0.0: **104** unconditional and **16** conditional/language
  (lt 7, tr 4, az 4 — `Final_Sigma` 1, `After_Soft_Dotted` 1,
  `More_Above` 3, `After_I` 2, `Not_Before_Dot` 2). Each record is
  `{ "code", "language"?, "condition"?, "lower", "title", "upper" }`:
  the mappings are `U+XXXX` lists and an **empty list is a deletion**
  (the Lithuanian `After_Soft_Dotted` U+0307 title/upper mappings, and
  the `After_I` lower mapping of U+0307 under tr/az). Sorted by code
  point, language, condition. The `language` and `condition` tokens are
  the UCD's verbatim.
- `folding` — the full case folding. `default` is the `CaseFolding.txt`
  statuses C (common) and F (full), **1,606** code points (`U+XXXX` →
  non-empty `U+XXXX` list); `turkic` is the status T entries — **2**
  (`U+0049` → `U+0131`, `U+0130` → `U+0069`) — applied over `default`
  for the `tr` / `az` languages. The status S (simple) entries are not
  carried: the full map already covers those code points. Sorted by
  code point.

## Counts and pins

`test/test_casing.rb` pins the counts and spot values (ß upper `SS`,
ǅ title self-map, İ lower `i` + U+0307, the tr/az `Not_Before_Dot`
`I` → `ı`, `More_Above` and `After_Soft_Dotted` lt entries, the
`Final_Sigma` `Σ` → `ς`, the folding of `ß` / `ẞ` / `ΐ`, the Turkic
entries), the sortedness of every map, and the subset builder carrying
the `casing` singleton family. `tools/verify_cldr.rb` checks the same
invariants plus the seal and the schema
(`schemas/casing.schema.json`).
