# The normalization compatibility data (NFKC/NFKD, composition exclusions)

`data/normalization.json` carries the Unicode Character Database 18.0.0
normalization compatibility data the rhoella reference's worker-Ractor
NFKC/NFKD path (and spec-correct NFC composition) consumes
(rhoella/rhoella#470, rhoella/rhoella-cldr#189). The canonical
decomposition table is not duplicated here: the reference already bakes
it as `Rhoella::Collation::NFD_DECOMPOSITIONS` (+
`CANONICAL_COMBINING_CLASSES`) for the worker-Ractor NFD/NFC path
(rhoella/rhoella#301).

## Provenance

Two UCD 18.0.0 files, sha256- and byte-size-pinned in
`tools/bake_normalization.rb` (`SOURCES`) and recorded in the artifact's
`source.files` (URL, sha256, bytes, header date where the file carries
one):

| file | sha256 | bytes |
|---|---|---:|
| `UnicodeData.txt` | `0736451de439ae7baf1425136617da495e09ee5afbe6e394374db7009ea08950` | 2,243,593 |
| `DerivedNormalizationProps.txt` | `98ac7f67d985fe781e317f6182e885e94cabb0c314769e6dd73e48b226931ccd` | 1,396,877 |

Base URL: `https://www.unicode.org/Public/18.0.0/ucd/`. The bake reads
the offline cache (`<CLDR_CACHE>/ucd-18.0.0/`, override with
`UCD_CACHE`); a sha256 mismatch raises.

## Shape

- `compatibility_decompositions` — code point (`U+XXXX`) → its raw
  one-step compatibility decomposition (a non-empty list of `U+XXXX`
  code points, the UnicodeData.txt field 5 code points after the tag).
  Exactly the **3,901** code points whose full NFKD differs from their
  full NFD (UnicodeData tagged `<font>`, `<compat>`, `<super>`, `<sub>`,
  `<circle>`, `<wide>`, `<narrow>`, `<small>`, `<vertical>`, `<square>`,
  `<fraction>`, `<noBreak>`, `<initial>`, `<medial>`, `<final>`,
  `<isolated>`). Keys are sorted ascending.
- `composition_exclusions` — the **1,120** `Full_Composition_Exclusion`
  code points of DerivedNormalizationProps.txt (script-specific
  exclusions + singleton decompositions + non-starter decompositions),
  sorted ascending and unique. A canonical composition pass must never
  compose one of these back to itself.

## How the consumer expands

NFKD of a code point:

1. if it is in `compatibility_decompositions`, expand its targets
   recursively through this table (69 targets are themselves
   compatibility entries in Unicode 18.0.0, e.g. U+3378 → `d m ²` with
   U+00B2 → `2`);
2. otherwise/afterwards, expand canonical decompositions with the
   reference's `NFD_DECOMPOSITIONS` table (28 compatibility targets are
   canonical decomposition entries, e.g. U+01C4 → `D Ž`), Hangul
   syllables (U+AC00..U+D7A3) algorithmically;
3. apply canonical ordering with `CANONICAL_COMBINING_CLASSES`.

NFKC = NFKD, then canonical composition from the reference's derived
composition pairs, skipping `composition_exclusions` (which also
subsumes the existing note that script-specific exclusions were not in
the baked NFD tables).

## Counts and pins

`test/test_normalization.rb` pins the counts and spot values across the
tag families (U+00A8 → space + combining diaeresis, U+FB01 → `fi`,
U+FF21 → `A`, U+2460 → `1`, U+3378 → `d m ²` → `d m 2`, U+FDFA,
U+1D400 → `A`), Hangul untouched, the composition-exclusion membership
(U+0958, U+0340, U+212B excluded; U+00C0, U+00C5, U+FB01 not), the
acyclic recursion, and the subset builder carrying the `normalization`
singleton family. `tools/verify_cldr.rb` checks the same invariants plus
the seal and the schema (`schemas/normalization.schema.json`).
