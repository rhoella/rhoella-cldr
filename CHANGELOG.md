# Changelog

Every notable change is documented here, newest first. The GitHub
Release objects are the canonical record — this file mirrors them
(rhoella/rhoella-cldr).

## [v0.2.58](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.58) — 2027-01-02

**The Unicode 18.0.0 casing data and the CLDR 49.1 supplementary register** (rhoella/rhoella#495; rhoella/rhoella-cldr#190, #191): seven new sealed artifacts — `casing.json` plus the six supplemental register artifacts — take the package to **1,332 artifacts / 67 family schemas**.

- **`data/casing.json`** (rhoella-cldr#190) — the UCD 18.0.0 case-mapping data for `case_map`: `simple` (the UnicodeData.txt fields 12–14 maps: **1,525** upper, **1,508** lower, **1,529** title — the 50 title self-maps carried verbatim), `special` (every SpecialCasing.txt entry: **120** — 104 unconditional + 16 conditional/language, lt 7 / tr 4 / az 4 — with lower/title/upper `U+XXXX` lists where an empty list is a deletion), and `folding` (the **1,606** default C+F entries and the **2** Turkic T entries). Sources sha256-pinned: `UnicodeData.txt` (`0736451d…`), `SpecialCasing.txt` (`8538dea5…`, 17,422 B), `CaseFolding.txt` (`a0047976…`, 88,776 B). `tools/bake_casing.rb`, `schemas/casing.schema.json`, `tools/verify_cldr.rb` `check_casing`, `test/test_casing.rb`, `docs/casing.md`; the `bake-repro` workflow fetches the two new UCD files; `ci.yml` runs the test.
- **The supplementary register** (rhoella-cldr#191) — six CLDR 49.1 supplemental artifacts: `script-metadata.json` (**184** scripts: rank, age, sample_char, id_usage, rtl, lb_letters, has_case, shaping_req, ime, density, origin_country, likely_language), `territory-info.json` (**258** territories, **1,630** language records: population, gdp, literacy_percent, languages → population_percent / official_status / writing_percent / literacy_percent), `primary-zones.json` (**11** territories → primary IANA zone), `calendar-data.json` (**18** calendars, **29** era records: calendar_system, inherit_eras, eras), `code-mappings.json` (**492** codes — 309 territories + 183 currency codes — alpha3 / fips10 / numeric verbatim), `language-groups.json` (**116** groups, **6,292** memberships of **6,278** distinct codes, with the reverse `by_language` index). Six bakers (`tools/bake_<family>.rb`), six schemas, `tools/verify_cldr.rb` `check_supplementary_register`, `test/test_supplementary_register.rb`, `docs/supplementary-register.md`; `ci.yml` runs the test.
- **Seal**: 1,332 artifacts / 67 family schemas; delta vs v0.2.57 adds the seven artifacts; the crate payload re-baked.

## [v0.2.57](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.57) — 2027-01-01

**The Unicode 18.0.0 normalization compatibility data** (rhoella/rhoella#470): `data/normalization.json` seals the two tables the Ruby reference's worker-Ractor NFKC/NFKD path (and spec-correct NFC composition) need — the canonical decomposition table itself stays in the reference (`Rhoella::Collation::NFD_DECOMPOSITIONS` + `CANONICAL_COMBINING_CLASSES`).

- **`compatibility_decompositions`** — the **3,901** `UnicodeData.txt` field-5 tagged decompositions (`<font>`, `<compat>`, `<super>`, `<sub>`, `<circle>`, `<wide>`, `<narrow>`, `<small>`, `<vertical>`, `<square>`, `<fraction>`, `<noBreak>`, `<initial>`, `<medial>`, `<final>`, `<isolated>`) — every code point whose full NFKD differs from its full NFD — as raw one-step `U+XXXX` → `U+XXXX` lists (a target may itself be a compatibility entry [69] or a canonical decomposition entry [28]; the consumer expands recursively with the canonical NFD table, Hangul algorithmically, then canonical ordering).
- **`composition_exclusions`** — the **1,120** `Full_Composition_Exclusion` code points of `DerivedNormalizationProps.txt` (the UAX #15 script-specific, singleton and non-starter composition exclusions), sorted.
- **Sources and provenance**: UCD 18.0.0 `UnicodeData.txt` (sha256 `0736451d…`, 2,243,593 B) and `DerivedNormalizationProps.txt` (sha256 `98ac7f67…`, 1,396,877 B), pinned in `tools/bake_normalization.rb` and recorded in `source.files`; the bake self-checks the diff-set identity (3,901) and acyclic recursion.
- **Schema, verify, tests, docs**: `schemas/normalization.schema.json`; `tools/verify_cldr.rb` `check_normalization` (provenance, U+XXXX shape, sorted unique keys/exclusions, non-empty mappings, no self-decomposition, acyclic recursion); `test/test_normalization.rb` (counts, tag-family pins, recursive expansion, exclusion membership, subset builder family); `docs/normalization.md`; the `bake-repro` workflow fetches the two files; `ci.yml` runs the test. **1,325 artifacts / 60 family schemas**.

## [v0.2.56](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.56) — 2027-01-01

**The Unicode 18.0.0 final UAX #14 LB12a rule override** (rhoella/rhoella-cldr#179, the follow-up to #177): CLDR 49.1's line rule `12.1` carries the pre-revision LB12a form `[^ $SP $BA $HY $HH] × $GL` (BA excluded). The Unicode 18.0.0 final UAX #14 revision 57 [187-C46] rule — verified against the live revision 57 text — is `[^SP HY HH] × GL`: “Do not break before NBSP and related characters, except after spaces and hyphens” (BA is not excluded, so a break between BA and GL is disallowed). `tools/bake_segmentation_rules.rb` now applies a second Unicode override — line rule `12.1` becomes `[^ $SP $HY $HH] × $GL` (the final UAX text in the artifact’s CLDR variable notation), recorded in the artifact’s `overrides` block with its Unicode source `UAX #14 revision 57 (Unicode 18.0.0) LB12a [187-C46]` and the CLDR 49.1 pre-revision text (same drop-when-adopted / raise-on-unexpected-text rules as the GB9c override); `data/segmentation-rules.json` re-baked (15,457 bytes; only rule 12.1 and the `overrides` array changed) and re-sealed in `data/manifest.json`. With the override the reference’s `tools/line_break_gate.rb` passes **every kind with 0 ruled** — grapheme 853/853, word 1,944/1,944, sentence 512/512, **line 19,346/19,346** (the 9 `line-break-lb12a-ba-gl` rulings are gone; 22,655 cases, 0 undocumented). `test/test_unicode_data.rb` pins the new rule text and the override record; `docs/unicode18-rules.md` and the README row document the sources and the effect. Delta vs v0.2.55: `segmentation-rules.json` changed (rule 12.1 + the second override record); no other artifact changed; the crate payload is re-baked.

## [v0.2.55](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.55) — 2027-01-01

**The UAX #14/#29 break-DFA tables** (rhoella/rhoella-cldr#179, 2027 backlog P1-9): `data/break-dfa.json` seals the Unicode 18.0.0 deterministic-finite-automaton tables from L2/26-135 *Finite automata for line breaking and segmentation* — the PRI #555 review files (PRI closed 2026-10-05 with the resolution that the feedback was incorporated and the UTS will be published; the tables are not yet in the UCD tree — UAX #14 revision 57 / UAX #29 revision 49 do not carry the new section and `Public/18.0.0/ucd/auxiliary/` has no DFA files, so the bake pins the exact `https://unicode.org/review/pri555/18.0.0/` files by sha256, byte size and `# Date:` header in `source.files` and records the document/PRI/status provenance). Per kind — grapheme (20 symbols / 14 states / 99 transitions), word (24/27/223, break types `Letter`/`Number`, 4 dictionary symbols), sentence (14/13/103, `Nonterminated`), line (72/144/7,592, `Mandatory`, the lookahead `ZW / CM`, 2 dictionary symbols, 8 shadow symbols) — the artifact carries the symbols (name, verbatim UnicodeSet definition, optional non-dictionary fallback symbol, the `[{...}]` string elements — `eot` and the line shadow symbols), the states (accepting Yes/No/lookahead, lookahead, break type), the transitions `[from, symbol, to]` and the `eot_symbol` (the symbol containing the string `eot`); plus the tailorings — the CSS line-break normal/loose `cj` mappings (27) and the Greek sentence tailoring (1). New `tools/bake_break_dfa.rb` (offline, sha256-pinned sources in `<CLDR_CACHE>/break-dfa-18.0.0/`; the `bake-repro` workflow fetches them), `schemas/break-dfa.schema.json`, `tools/verify_cldr.rb` `check_break_dfa` invariants (unique symbol/state names, referential integrity of every transition, accepting/lookahead coherence, fallback and eot resolvability, tailoring shape, provenance), `test/test_unicode_data.rb` checks (counts, EOT symbols, lookahead, dictionary fallbacks, shadow symbols, tailorings, and every property reference in every symbol and tailoring resolving against `unicode-properties.json` — UAX #44 loose matching for `[:LineBreak = Complex_Context:]`), and `docs/break-dfa.md` (artifact shape, provenance, the L2/26-135 §9.3.2 pseudocode, and the engine notes for the Rust core fast path — `\N{...}` appears only in the Greek sentence tailoring: U+003B / U+037E). The seal is 1,324 artifacts (+1) across 59 family schemas.

## [v0.2.54](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.54) — 2026-12-31

**The Unicode 18.0.0 segmentation rule revisions in the sealed artifacts** (rhoella/rhoella-cldr#177): CLDR 49.1's `common/segments/root.xml` predates the Unicode 18 UAX #29/#14 rule revisions, so `data/segmentation-rules.json` now carries the Unicode 18 final GB9c text and records every replacement in a new top-level `overrides` array.

- **GB9c** (UAX #29 revision 48, Unicode 18.0.0, [187-C47]): grapheme rule `9.3` is `\p{Indic_Conjunct_Break=Linker} \p{Indic_Conjunct_Break=Extend}* × \p{Indic_Conjunct_Break=Consonant}` (the pre-revision CLDR form required a leading `InCB=Consonant`); `tools/bake_segmentation_rules.rb` applies the override after the CLDR parse, records `{ruleset, rule_id, source, unicode_rule, cldr_rule}` in `overrides`, drops an override once a future CLDR release adopts the Unicode text, and raises on unexpected rule text. The CLDR variable definitions stay verbatim.
- **LB12a** (UAX #14 revision 57 [187-C46]) and the **Line_Break reassignments** [187-C45] (`U+2012`/`U+2013` HH→BA, `U+00AD` BA→HH) are already final in CLDR 49.1's line rule `12.1` (`[^ $SP $BA $HY $HH] × $GL`) and the UCD 18.0.0 `DerivedLineBreak.txt` values the property bake reads — no override needed; with the GB9c override the UCD 18.0.0 break-test gate passes grapheme 853/853 (the 10 revision rulings are gone) and leaves only the documented LB12a test-data note on line breaks.
- **Schema, verify, tests, docs**: `schemas/segmentation-rules.schema.json` gains the optional `overrides` array (`$defs.rule_override`); `tools/verify_cldr.rb` validates that each override names an existing rule whose baked text is the recorded Unicode rule; `test/test_unicode_data.rb` pins the GB9c text, the override record, the LB12a rule text, the Line_Break values and the Indic_Conjunct_Break values; `docs/unicode18-rules.md` records the sources and the effect. Delta vs v0.2.53: `segmentation-rules.json` changed (new `overrides` block, rule 9.3 text); no other artifact changed.

## [v0.2.53](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.53) — 2026-12-31

**The CLDR 49 new data features and the CLDR 49.1 audit** (rhoella/rhoella-cldr#176, #180): the date/time additions, the nested-bracket replacement, the alt-utc GMT forms and the client coverage data are now baked, and the CLDR 49.1 additions are audited and pinned by tests.

- **`data/date-formats/<locale>.json`** (`tools/bake_date_formats.rb`) gains four CLDR 49 fields: `day_of_months` — the ordinal-day patterns (`dayOfMonths`, **CLDR Technical Preview**), carried by the 19 locales whose source has the data (`en*`, `fr*`, `ka`, `mk`, `uk`; 49.1 ships the `format`/`abbreviated` width only; absent where the source has none); `append_items` — the 13-key `appendItems` glue map (`Date-Timezone` "{0} {1}", `Time-Day-Of-Week`, …) on all 96 locales; `numeric_separators` — `numeric_date_separator`/`numeric_time_separator` (**Technical Preview**) on all 96; `placeholder_boundary_spacing` — the `{scopes, type, spacing}` records from `cldr-misc-full` `characters.json` (the one CLDR 49 record: `datetime`/`digit-digit`/`" "`) on all 96.
- **`data/display-names/<locale>.json`** (`tools/bake_display_names.rb`) gains `nested_bracket_replacement` — the bracket map `( → [`, `（ → ［`, `) → ]`, `） → ］` from `characters.json` on all 96 locales.
- **`data/time-zones/<locale>.json`** (`tools/bake_time_zones.rb`) gains the CLDR 49 alt-utc forms of the GMT formats: `formats.gmt_format_alt_utc` and `formats.gmt_unknown_format_alt_utc` (the localized “UTC” equivalents — `en` `UTC{0}`/`UTC+?`, `ar` the localized wording) on all 96 locales.
- **`data/client-coverage.json`** — the new root artifact (`tools/bake_client_coverage.rb`), the CLDR 49 client path-coverage data (**Technical Preview**, `cldr-core/pathCoverage/*.txt`): 551 locales, 4,968 LDML path rules, 10,159 level tests, 2,270 `%variables`; per locale the `import` (the file's import chain), the variable lists and the ordered level tests (`core`/`basic`/`moderate`/`modern`/`comprehensive`) with each rule's `else` level — the Tech Preview text format preserved structurally.
- **CLDR 49.1 audit** (rhoella/rhoella-cldr#180, `test/test_cldr49.rb`): the new units are in `units/<locale>.json` `forms.{long,short,narrow}` for all 96 locales (`force-poundal` poundal, `force-dyne` dynes, `length-milliinch` US mil); the new plural/ordinal rules are in `plural-rules.json` (`es`/`af`/`bg` ordinals, `gl`/`vi` cardinals); the expanded number-spellout RBNF rules are in `rbnf/` (counts pinned: ca 21+5, it 33+3, hr 44, el 21+1, ro 9+1, uk 54+4); the pre-Meiji Japanese era data is gone (`calendars/ja.json` japanese eras are exactly `232`–`236` — 明治/大正/昭和/平成/令和); `nestedBracketReplacement` is baked. Deferred/not applicable: `typeValue` (the 49.1 cldr-json export ships only a minimal `typeValues.json` of `no`/`yes`; the option names live in `display-names` `types`) and `numberSystem` in currency formats (no 49.1 cldr-numbers entry carries it). The full checklist, with Technical Preview marks and sources, is `docs/cldr49-migration.md`.
- **Schemas + verify + tests**: `schemas/client-coverage.schema.json` (new) and the extended `schemas/date-formats.schema.json`, `schemas/display-names.schema.json`, `schemas/time-zones.schema.json` (58 family schemas); `tools/verify_cldr.rb` gains `check_client_coverage` (level vocabulary, import targets, variable chains, matcher shapes, `%variable` references resolving along the import chain); `test/test_cldr49.rb` (11 checks, wired into CI); the subset builder treats `client-coverage` as a singleton family automatically (`--families client-coverage`); the json-tree bins for display-names and time-zones are re-baked (571 binaries, 727 baked entries).
- Version 0.2.53. Delta vs v0.2.52: **+1 added** (`client-coverage.json`), 0 removed, **291 changed** (96 date-formats, 96 display-names, 96 time-zones, their family manifests and the package manifest); 1,323 artifacts sealed, 58 family schemas; `rust/payload.tar.zst` re-baked.

## [v0.2.52](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.52) — 2026-12-31

**`unicode-properties.json`: the UCD `@missing` defaults honored** (rhoella/rhoella#442): `tools/bake_unicode_properties.rb` ignored the `@missing` default declarations in the UCD property source files and filled every gap with the global default. The bake now parses each source file's `@missing` lines (resolving the value names through `PropertyValueAliases.txt`) and applies them: explicit rows win, then the specific-range defaults (a later `@missing` line overrides an earlier one for the same code point), then the global default — which is also validated against the file's own global declaration.

- **`Line_Break`** (`DerivedLineBreak.txt`): 46,189 unassigned code points move from `XX` to their declared defaults — `PR` for U+20C5..U+20CF (the currency-symbol block default, 11 code points) and `ID` for 46,178 code points in 37 ranges: U+FA6E..U+FA6F, U+FADA..U+FAFF, the unassigned gaps in U+1F000..U+1F7FF and U+1F900..U+1FAFF, U+1FC00..U+1FFFD, U+2A6E0..U+2A6FF, U+2B81F, U+2CEAE..U+2CEAF, U+2EBE1..U+2EBEF, U+2EE5E..U+2F7FF, U+2FA1E..U+2FFFD, U+3134B..U+3134F, U+3347A..U+3CFFF and U+3FC40..U+3FFFD.
- **`East_Asian_Width`** (`DerivedEastAsianWidth.txt`): 44,837 unassigned code points move from `N` to `W` — U+FA6E..U+FA6F, U+FADA..U+FAFF, U+2A6E0..U+2A6FF, U+2B81F, U+2CEAE..U+2CEAF, U+2EBE1..U+2EBEF, U+2EE5E..U+2F7FF, U+2FA1E..U+2FFFD, U+3134B..U+3134F, U+3347A..U+3CFFF, U+3FC40..U+3FFFD.
- No other property changes: the global `@missing` defaults (Other, Unknown, No_Block, Not_Reordered → 0, None, Neutral, False) were already the bake's defaults and are now checked against the declarations. The artifact shape is unchanged; 26,312 → 26,237 ranges (adjacent filled defaults merge with the surrounding ranges).
- Clears the reference line-break gate's `line-break-property-default` ruling: over the UCD 18.0.0 `LineBreakTest.txt` the line rules now pass 19,337 / 19,346 with 9 ruled (`line-break-lb12a-ba-gl`) and 0 undocumented (was 19,262 pass / 75 ruled); the full gate is 22,655 cases, 0 undocumented.
- `test/test_unicode_data.rb` gains the `@missing` assertions (U+1FFFD `ID`, the CJK and emoji-block unassigned ranges, U+20C5 `PR`, U+FA6E `W`, explicit rows winning, the global defaults).
- Version 0.2.52. Delta vs v0.2.51: 1 changed (`unicode-properties.json`), 0 added, 0 removed; 1,322 artifacts sealed, 57 family schemas; `rust/payload.tar.zst` re-baked.

## [v0.2.51](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.51) — 2026-12-31

**Unicode segmentation data and CLDR transforms + unit conversion** (rhoella/rhoella#442, #445): the data layer for the two CLDR capabilities the package did not carry — four new sealed artifacts, their schemas and verify invariants, and the offline bakers.

- **`data/unicode-properties.json`** (`tools/bake_unicode_properties.rb`): the Unicode Character Database **18.0.0** — the UCD that CLDR 49 is built on (`allkeys_CLDR.txt`: UCD 18.0.0) — property tables the CLDR segmentation rules and CLDR transform rules match on: `General_Category` (the 30 categories plus the group unions C, L, LC, M, N, P, S, Z), `Script`, `Block`, `Canonical_Combining_Class`, `East_Asian_Width`, `Grapheme_Cluster_Break`, `Word_Break`, `Sentence_Break`, `Line_Break`, `Indic_Conjunct_Break` and the binary properties `Extended_Pictographic`, `Ideographic`, `Cased`, `Case_Ignorable`, `Lowercase`, `Uppercase`, `Soft_Dotted`, `Logical_Order_Exception` — 18 properties, 26,312 code point ranges, each value list sorted and disjoint and the union of every property covering U+0000..U+10FFFF exactly once (UCD defaults materialized: Other/XX/N/Unknown/No_Block/0/None/False). `property_aliases` (every `PropertyAliases.txt` name/abbreviation: gc, sc, blk, ccc, ea, GCB, WB, SB, lb, InCB, ExtPict, …) and `value_aliases` (every `PropertyValueAliases.txt` short/long name: `Alphabetic`→`AL`, `Nonspacing_Mark`→`Mn`, `Above`→`230`, `Latn`→`Latin`, …) make `\p{Prop=Value}`, `\p{Prop}` and `[:...:]` (the CLDR rule syntax) resolve identically in every leg. The 14 UCD source files are sha256-pinned in the baker.
- **`data/segmentation-rules.json`** (`tools/bake_segmentation_rules.rb`): the CLDR 49.1 segmentation rules from the CLDR repository's `common/segments/*.xml` (an XML source — cldr-json sorts rule ids alphabetically and loses the rule order): the four root chains in CLDR source order — grapheme (18 variables, 13 rules), word (22/22), sentence (18/11), line (67/84) — plus the five locale override sections (el sentence `$STerm`, en-US-POSIX word `$MidNumLet`/`$MidNum`, ja word Hiragana/Ideographic rules 13.3/13.4 + variables, zh and zh-Hant line variables). Rule text is verbatim (trimmed of XML indentation). Sentence-break suppressions stay in `segmentations.json` (`suppressions_artifact`); the property tables are `unicode-properties.json` (`properties_artifact`).
- **`data/transforms.json`** (`tools/bake_transforms.rb`): all **380** CLDR 49 transforms from `common/transforms/*.xml` — id, alias tokens, backward aliases, source/target, direction (45 both-direction), visibility (27 internal), variant, draft status (62 contributed/provisional) and the `tRule` text **verbatim** — plus a 629-token alias index mapping every forward alias (CLDR ids like `Cyrillic-Latin`, BCP 47-style `und-Latn-t-und-cyrl`) and every backward alias (`Latin-Cyrillic`) to `{transform, direction}`. Internal transforms without an alias attribute take the file name as their id (`Bengali-InterIndic`); a both-direction transform without a declared backwardAlias carries the derived `<target>-<source>` token (`Spacedhan-Han`). Scope: all 380 ship; none deferred. The rule text is not parsed by the bake — engines interpret the CLDR transform rule syntax against `unicode-properties.json`.
- **`data/unit-conversion.json`** (`tools/bake_unit_conversion.rb`): the CLDR 49.1 `common/supplemental/units.xml` tables (an XML-only supplemental): 32 unit prefixes (SI power10 + IEC power2), 19 unitConstants, 48 unit quantities (quantity → base unit, simple flag) with the reverse `base_units` map, 157 convertUnits (source unit → base unit, systems list, 156 factor/offset conversions + the `beaufort` special), the unitIdComponents token lists and the deprecated unitAlias/usageAlias replacements. Factor/offset expressions are evaluated exactly as rationals with the CLDR grammar (`*` binds more tightly than `/`: `1/360*60*60` = 1/(360·60·60); `gal_to_m3/16*48` = gallon/(16·48)) and sealed as decimal strings (exact when terminating, else 30 significant digits) beside the raw expression; conversion to base is `value × factor + offset`, back `(base − offset) / factor`. Unit preferences stay in `unit-preferences.json` (`unit_preferences_artifact`).
- **Schema + verify**: `schemas/{unicode-properties,segmentation-rules,transforms,unit-conversion}.schema.json` (57 family schemas); `tools/verify_cldr.rb` gains four invariant checks — property-table range sanity and exact coverage, alias resolution, root ruleset shape with unique rule ids, transform alias-index completeness, and unit/quantity/factor consistency. `tools/cldr_common_source.rb` is the shared reader for the cached CLDR common archive (`cldr-common-49.1.zip`, extracted tree or zip fallback).
- **Tests + CI**: `test/test_unicode_data.rb` (11 checks: table coverage, lookups, aliases, every Unicode property reference in every baked CLDR segmentation and transform rule resolving, rule order, transform alias index, evaluated unit conversions — foot→inch = 12 exact, mile→kilometre 1.609344, 0 °C = 32 °F) wired into the CI verify job; `.github/workflows/bake-repro.yml` fetches the CLDR 49.1.0 sources and the UCD 18.0.0 files (the pinned CLDR 49.1 `cldr-common-49.1.zip` replaces the 49.0 archive).
- Version 0.2.51. Delta vs v0.2.50: **+4 added** (`segmentation-rules.json`, `transforms.json`, `unicode-properties.json`, `unit-conversion.json`), 0 removed, 0 changed; no existing artifact changed. 1,322 artifacts sealed, 57 family schemas; `rust/payload.tar.zst` re-baked.

## [v0.2.50](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.50) — 2026-12-31

**Data distribution: subset builder + verified on-demand HTTP loaders** (rhoella/rhoella-cldr#169): the answer to "most hosts need a handful of locales, not 170.6 MB" — a locale/family subset builder and verified on-demand HTTP loaders in every leg, with the full package and every offline loader unchanged.

- **Subset builder** — `tools/subset_package.rb`: `ruby tools/subset_package.rb --src data --out DIR --locales en,ja[,zh-Hant] [--families a,b]` (and `--list-families`) writes a complete sealed package directory carrying only the artifacts the chosen locales and families need: root-level singletons by family (basename without `.json`), `<family>/<locale>.json` for the chosen locales (`annotations`, `annotations-derived`, `calendars`, `collation`, `currencies`, `date-fields`, `date-formats`, `date-intervals`, `delimiters`, `display-names`, `person-names`, `rbnf`, `time-zones`, `units`), a named variant with its base locale (`collation/de-u-co-phonebk.json` with `de`), the family indexes and `collation/root.json` with their family, and every baked `.bin` whose `source` artifact is included; `delta.json` is excluded. The subset's `manifest.json` is exactly `{cldr_release, locales (chosen, source-manifest order), artifacts, baked}`, with the source manifest's seal entries copied verbatim and sorted by path — byte-deterministic (the same arguments produce a byte-identical tree). Unknown locales or families are refused loudly; the output directory must not exist or be empty (the tool never deletes files). After writing, the subset is verified by `tools/verify_cldr.rb DIR` and a summary printed. Measured (all families): `en` 62 artifacts / 10.4 MB, `en,ja` 76 / 12.4 MB, `en,ja,zh,zh-Hant` 104 / 20.4 MB against the full package's 1,318 artifacts / 170.6 MB.
- **`tools/verify_cldr.rb [DIR]`** now verifies any sealed package directory (subset or full); on a subset directory the coherence invariants apply within the families it carries (a carried root singleton like `number-symbols.json` must cover the subset's locales; `rbnf` may be absent only for bo/eu/gl/nb/xh/zu). `tools/schema_check.rb` gains `strict_families:` for the same reason.
- **Verified on-demand HTTP loaders**: fetch `manifest.json` once, then only the artifacts a call needs; each artifact's sha256 and byte size is verified against the manifest BEFORE it is parsed or served, a mismatch raises the wrapper's data error naming the artifact (never cached), verified artifacts are cached per loader instance, and an optional manifest digest pin (`manifestSha256` / `manifest_sha256`) anchors the trust root:
  - TypeScript/JavaScript: `rhoella-cldr/fetch` — `remote(baseUrl, { fetch?, manifestSha256?, sha256? })` returns a `RemoteCldr` with `manifest`, `locales`, `artifactBytes`, `loadArtifact`, `verify`, `calendar`, `rbnf`, `pluralRules`, `listPatterns`, `numberSymbols`. `ts/src/fetch.ts` carries no static Node imports (global `fetch` + WebCrypto `crypto.subtle` SHA-256; `node:crypto` fallback), exported as the new `./fetch` subpath; the main entry re-exports `remote`; `CldrDataError` moves to `ts/src/errors.ts` (re-exported unchanged).
  - Python: `rhoella_cldr.remote(base_url, *, fetch=None, manifest_sha256=None)` / `RemotePackage` (urllib + hashlib, stdlib only).
  - Ruby: `Rhoella::Cldr::Remote.new(base_url, http: nil, manifest_sha256: nil)` in `lib/rhoella/cldr/loader.rb` (`require "rhoella/cldr/loader"`; Net::HTTP + Digest::SHA256, `Rhoella::Cldr::DataError`).
  - Rust: the crate embeds its data and carries no network stack — `parse_manifest(bytes)` and `verify_artifact(&manifest, name, bytes)` are the public in-memory seam for a host's own HTTP client (the same UnknownArtifact / SealMismatch / SizeMismatch errors).
- **Packaging decision**: the subset builder and the on-demand HTTP loaders ship; per-locale/per-region *registry* package splits (npm scoped packages, PyPI extras, gem variants, crate features) are explicitly deferred to the owner decision. Documented in `docs/data-distribution.md` (decision tree, selection rules, measured sizes, loader APIs).
- **Tests**: `test/test_subset_package.rb` (determinism, manifest shape, contents, verification + tamper rejection, collation root/variant, refusals) and `test/test_loader.rb` (Ruby loader) wired into CI; `ts/test_fetch.ts` (injected fetch + loopback HTTP with the platform fetch/WebCrypto), `python/tests/test_remote.py` (injected fetch + loopback urllib), the Rust `fetched_manifest_and_artifacts_verify_in_memory` test.
- Version 0.2.50; no CLDR artifact changed (the JSON artifacts are byte-identical to v0.2.49 — the delta against v0.2.49 is empty; `data/delta.json` and `data/manifest.json` re-sealed for the version, `rust/payload.tar.zst` re-baked).

## [v0.2.49](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.49) — 2026-12-30

**Baked JSON trees** (rhoella/rhoella#440, second slice of the zero-copy binary artifacts wave): the binary form of the nested CLDR families — `tools/json_tree_bin.rb` (format `json-tree-v1`, magic `RHJT`, little-endian: a deduplicated string table, int/float tables, an entry table and a node table whose containers own consecutive child slots; keys keep document order) written beside each JSON source by `tools/bake_json_trees.rb`: `units/<locale>.bin` (96), `display-names/<locale>.bin` (96), `currencies/<locale>.bin` (96), `time-zones/<locale>.bin` (96), `calendars/<locale>.bin` (96), `rbnf/<locale>.bin` (90) and `subdivision-names.bin` (1) — 571 binaries, each round-trip checked against its JSON source by the baker, sealed in the family manifests' (where one exists) and the package manifest's `baked` map. The JSON artifacts stay the source and the fallback. `verify_cldr.rb` dispatches the baked magic/version by the manifest `format` id (`json-tree-v1` added to the schema's `baked_entry.format` enum); the crate payload now excludes every `.bin` (the crate embeds JSON only — the UCA root binary goes with them). JSON artifacts are byte-identical to v0.2.48.

## [v0.2.48](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.48) — 2026-12-30

**Baked annotation maps** (rhoella/rhoella#440): the binary form of `annotations/<locale>.json` and `annotations-derived/<locale>.json` — `tools/annotation_map_bin.rb` (format `annotation-map-v1`, magic `RHAN`, little-endian) writes `annotations/<locale>.bin` / `annotations-derived/<locale>.bin` beside each JSON source: a sorted emoji-key table and a per-key record (default / tts string arrays) read by reference through an mmap in the Rust core. 155 binaries (78 annotations + 77 derived, 306,110 entries) sealed in each family manifest's and the package manifest's `baked` map; the JSON artifacts stay the source and the fallback (wasm leg, in-memory packages, big-endian hosts). `verify_cldr.rb` dispatches the baked magic/version by the manifest `format` id; the schema's `baked_entry.format` enum gains `annotation-map-v1`. The JSON artifacts are byte-identical to v0.2.47; the crate payload (`rust/payload.tar.zst`) packs the JSON artifacts only — the annotation binaries are excluded to stay under crates.io's 10 MiB cap.

## [v0.2.47](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.47) — 2026-12-30

**CLDR 49.1.0** (rhoella/rhoella-cldr#167): the upstream maintenance release on the 49 line (cldr-json 49.1.0, published 2026-12-24) — all 1,318 artifacts re-baked at `cldr_release: "49.1.0"`; `CLDR_RELEASE` defaults move to 49.1.0. The semantic data change is four `date-formats` skeleton weekday patterns fixed (`GyMMMMEd`/`GyMEd`: `Y` → `y` in de, de-AT, de-CH, pt); the rest of the delta carries the release string (and the family manifests whose hashes move with it).

**Subdivision display names** (rhoella/rhoella#435): new `data/subdivision-names.json`, baked from `cldr-subdivisions-full` — 92 baked locales carry their table through the subtag ladder (`inherited_from`; `names` code → display name): `en` the full 5,425-name set (`ad02` → "Canillo", `gbeng` → "England"), the other locales the localized entries they define (3 in most). The package carries no names for bo, eo, nb, xh; English remains the full table.

**Number config completion** (rhoella/rhoella#436): new `data/number-patterns.json`, baked from `numbers.json` (latn numbering system) — per locale the scientific pattern (`scientific_pattern`: `#E0` for most, `[#E0]`/`#` for the rest), the rational patterns (`rational_pattern` `{0}⁄{1}`, `rational_integer_pattern`, `rational_integer_pattern_alt`, `rational_usage`) and `misc_patterns` (`approximately`, `atLeast`, `atMost`, `range`) — 96 locales.

**Locale display pattern** (rhoella/rhoella#437): every `display-names/<locale>.json` gains `locale_display_pattern` from `localeDisplayNames.localeDisplayPattern` — `locale_pattern` ("{0} ({1})"), `locale_separator` ("{0}, {1}"), `locale_key_type_pattern` ("{0}: {1}") — 96 locales.

Delta vs v0.2.46: +2 added (`number-patterns.json`, `subdivision-names.json`), 0 removed, 679 changed (572 release-string only; 97 display-names — the new `locale_display_pattern`; 5 date-formats; 5 family manifests). 1,318 artifacts sealed, 53 family schemas.

## [v0.2.46](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.46) — 2026-12-28

The baked UCA root (rhoella/rhoella#398): `collation/root.bin` — the UCA 16.0.0 root table (39,407 weight keys: 38,443 single code points and 964 contractions; 45,509 elements; 934 combining classes; assigned ranges) as sorted little-endian tables the Rust core reads by reference through an mmap — sealed beside its JSON source in the manifest's new `baked` map (`{sha256, bytes, source: "collation/root.json", format: "uca-root-v1"}`; 1,376,648 bytes against the 2,331,620-byte JSON). The JSON stays the source of truth and the fallback: a package without the baked form serves from JSON. `tools/uca_root_bin.rb` is the writer; `tools/bake_collation.rb` emits and seals the baked file; `manifest.schema.json` and `family-manifest.schema.json` gain the optional `baked` map (`cldr-common.schema.json` gains `$defs.baked_entry`); `tools/verify_cldr.rb` checks every baked seal, byte size, source membership and the format magic/version, and requires every `*.bin` on disk to be sealed. The gemspec packs `data/**/*.bin`; the npm and Python packages carry the data tree whole; the crate payload is re-baked. Data delta vs v0.2.45: no artifact content changed except `collation/manifest.json` (its `baked` entry).

## [v0.2.45](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.45) — 2026-12-25

CI release — no artifact or gem content changed; the seal's 1,316 artifact hashes are the v0.2.44 set and the delta against v0.2.44 is empty by content.

- **Ruby 4.1** (rhoella/rhoella-cldr#157): the Ruby CI jobs (`verify`, `gem-smoke`) now run as a matrix on 4.0 and 4.1; the lanes resolve through ruby-builder and run 4.1.0 final once its build is published. Verified by hand on Ruby 4.1.0 final (released 2026-12-25): `tools/verify_cldr.rb` (1,316 artifacts verify, 51 family schemas validate), `tools/bake_delta.rb` leaves the committed delta current, the crate-payload gates, and the built gem installed + seals verified from the install.

## [v0.2.44](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.44) — 2026-12-23

Package hygiene release — no artifact content changed; the seal's 1,316 artifact hashes are the v0.2.43 set and the delta against v0.2.43 is empty by content.

- The **crate payload is re-baked from the 0.2.43 data tree** (rhoella/rhoella-cldr#149): `rust/payload.tar.zst` had been baked while the embedded `manifest.json`/`delta.json` were still the 0.2.41 pair, so the published `rhoella-cldr` crate reported stale versions from inside the payload. The `tools/payload_check.rb` gate — a payload-only re-bake is accepted when the decompressed tar is byte-identical — is part of `tools/bake_all.rb`'s CHECK, and CI's verify job now bakes and checks the payload on every run (rhoella/rhoella-cldr#150, #151).
- **Package metadata** (rhoella/rhoella#296): npm `keywords` + `bugs`; crates `keywords`, `categories`, `documentation`.
- **CI hardening** (rhoella/rhoella-cldr#150–#153): the payload freshness gate, the tar-based payload check (compressed bytes may differ across zstd CLI versions — the decompressed tar may not), pinned bake-repro gems (moxml 0.6.64, nokogiri 1.19.7) and the workflow concurrency group.
- Dependency updates: zstd 0.14.5 (`/rust`), typescript 7.1.2, tsx 4.23.16 and the metanorma/ci reusable pin.

## [v0.2.43](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.43) — 2026-12-19

The **JSON Schemas** join the package (`rhoella/rhoella#265`): `schemas/` holds one JSON Schema (draft 2020-12) per artifact family — `manifest.schema.json`, `delta.schema.json`, `family-manifest.schema.json` (every `<family>/manifest.json`), `collation-root.schema.json` (`collation/root.json`) and 48 `<family>.schema.json` files covering both `<family>/<locale>.json` and `<family>.json`, with the shared definitions in `cldr-common.schema.json`. `tools/schema_check.rb` validates all 1,316 sealed artifacts against the schemas (stdlib-only draft-2020-12 subset validator); `tools/verify_cldr.rb` embeds the same check as its third gate — THE SEAL, THE INVENTORY, THE SCHEMA. The gem, npm and PyPI wrappers ship `schemas/` next to `data/`. No artifact content changed — the seal's 1,316 artifact hashes are the v0.2.42 set; the delta against v0.2.42 is empty by content.

## [v0.2.42](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.42) — 2026-12-19

Build hygiene (`rhoella/rhoella#263`): `tools/bake_all.rb` runs the whole offline bake pipeline in its canonical order (bake_cldr, every family bake, bake_delta x2, the crate payload, verify_cldr) and fails when the re-bake leaves `data/` or `rust/payload.tar.zst` dirty; `tools/bake_delta.rb` writes `manifest.json` with its artifacts in canonical (path-sorted) order; `.github/workflows/bake-repro.yml` runs the reproduction rehearsal weekly and on dispatch (fetching the pinned CLDR 49 archives into the cache first). `bake_collation.rb`'s UCD URL constant is fixed (`Public/<uca>/ucd/UnicodeData.txt`). No artifact content changed — the seal's 1,316 artifact hashes are the v0.2.41 set; the delta against v0.2.41 is empty by content.

## [v0.2.41](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.41) — 2026-12-19

The **regional-grouping scope** joins the sealed package (`rhoella/rhoella#261`): `tools/bake_rg_scope.rb` seals the global `data/rg-scope.json` (1,566 bytes) from the CLDR repository's `common/supplemental/rgScope.xml` — an XML-only supplemental, not projected into cldr-json — the 16 ordered `<rgPath>` XPath declarations of the region-grouped value arrays (`currencyData/fractions`, `calendarPreferenceData`, `weekData`, `timeData`, `measurementData`, `unitPreferenceData`).

`verify_cldr` confirms 1,316 artifacts against the seal; the delta adds 1 artifact against v0.2.40. The crate payload (`rust/payload.tar.zst`) is re-baked.

## [v0.2.40](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.40) — 2026-12-19

Three numbers.json families join the sealed package:

- **compact decimal formats** (`rhoella/rhoella#254`): `tools/bake_compact_decimals.rb` seals the global `data/compact-decimals.json` (138,147 bytes) — the 96 baked locales' short/long magnitude maps from `decimalFormats-numberSystem-latn` (`1000-count-other` → "0K" short / "0 thousand" long; fr long 1000 → the literal "1" exception "mille").
- **currency spacing** (`rhoella/rhoella#260`): `tools/bake_currency_spacing.rb` seals the global `data/currency-spacing.json` (21,639 bytes) — the per-locale `currencyFormats-numberSystem-latn.currencySpacing` rules: `before_currency` / `after_currency`, each with `currency_match`, `surrounding_match` and `insert_between`.
- **numbering-system symbols** (`rhoella/rhoella#262`): `tools/bake_numbering_system_symbols.rb` seals the global `data/numbering-system-symbols.json` (22,029 bytes) — every numbering system each locale's numbers.json carries (112 system records across the 96 locales; 16 locales carry two — ar arab/latn, zh hanidec/latn, hi deva/latn, …), each in the number-symbols record shape (the five symbols + the decimal, percent and currency standard patterns).

`verify_cldr` confirms 1,315 artifacts against the seal; the delta adds 3 artifacts against v0.2.39. The crate payload (`rust/payload.tar.zst`) is re-baked.

## [v0.2.39](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.39) — 2026-12-19

Five cldr-misc families join the sealed package:

- **locale layout** (`rhoella/rhoella#259`): `tools/bake_layout.rb` seals the global `data/layout.json` (96 baked locales, via the subtag ladder) — `character_order` (`left-to-right` / `right-to-left`) and `line_order` (`top-to-bottom`).
- **context transforms** (`rhoella/rhoella#256`): `tools/bake_context_transforms.rb` seals the global `data/context-transforms.json` — the `usage` → `context` → transform map (`titlecase-firstword` / `no-change`) from CLDR 49 `cldr-misc-full`; the 48 locales whose ladder declares none take `{}`.
- **character labels** (`rhoella/rhoella#257`): `tools/bake_character_labels.rb` seals the global `data/character-labels.json` — the `labels` map (86 keys for `en`) and the `patterns` map (`{0} — all`, `{0}: {1}`, the pluralized `strokes_count_*` templates).
- **typographic names** (`rhoella/rhoella#258`): `tools/bake_typographic_names.rb` seals the global `data/typographic-names.json` — `axis_names`, `style_names` and `feature_names`.
- **exemplar characters** (`rhoella/rhoella#255`): `tools/bake_exemplar_characters.rb` seals the global `data/exemplar-characters.json` — the snake_cased characters record (`exemplar_characters` main, `auxiliary`, `index`, `numbers`, `punctuation`, `ellipsis`, the lenient/stricter scope sets and the rest).

`verify_cldr` confirms 1,312 artifacts against the seal; the delta adds 5 artifacts against v0.2.38. The crate payload (`rust/payload.tar.zst`) is re-baked.

## [v0.2.38](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.38) — 2026-12-18

Three families join the sealed package:

- **segmentations** (`rhoella/rhoella#249`): `tools/bake_segmentations.rb` seals the global `data/segmentations.json` (17,388 bytes) from CLDR 49 `cldr-segments-full` — the 12 locales' segmentation metadata: the SentenceBreak `standard` suppression lists (`en` 151, `de` 241, `es` 164, `fr` 82, `it` 45, `pt`, `ru`), the `variables` and the `segment_rules` for the break types.
- **units grammatical variants** (`rhoella/rhoella#250`): `tools/bake_units.rb` widens the `units/<locale>.json` entries with the per-unit `gender` (long form; 45 locales) and the case-qualified `grammatical` patterns (`{case => {count category => pattern}}` — 15 case values, ~34k field entries across the locales).
- **derived emoji annotations** (`rhoella/rhoella#251`): `tools/bake_annotations_derived.rb` seals the per-locale family `data/annotations-derived/<locale>.json` (77 locales, 167,512 entries) plus the family index `data/annotations-derived/manifest.json` from CLDR 49 `cldr-annotations-derived-full` — the annotation tables for the derived emoji (skin-tone and gender sequences).

`verify_cldr` confirms 1,307 artifacts against the seal; the delta adds 79 artifacts and changes 50 (the units files) against v0.2.37. The `rhoella-cldr` Rust crate now embeds the sealed tree as a zstd payload (`rust/payload.tar.zst`, ~7.3 MB — `tools/bake_crate_payload.rb`) unpacked by `build.rs` at build time, keeping the crate under crates.io's 10 MiB upload cap (the raw `data/` tree is ~80 MiB).

## [v0.2.37](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.37) — 2026-12-18

The **person names** join the sealed package (`rhoella/rhoella#245`): `tools/bake_person_names.rb` seals the per-locale family `data/person-names/<locale>.json` (95 locales) plus the family index `data/person-names/manifest.json` from CLDR 49 `cldr-person-names-full` — the per-locale person-name records: `givenFirst` / `surnameFirst` locale lists, the default `formality` and `length`, `nativeSpaceReplacement` / `foreignSpaceReplacement`, `initial` / `initialSequence`, the `personName` pattern graph (order × length × usage × formality) and `sampleName`.

`verify_cldr` confirms 1,228 artifacts against the seal; the delta adds 96 artifacts against v0.2.36.

## [v0.2.36](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.36) — 2026-12-18

The **BCP 47 keyword registry** and the **subdivision and zone aliases** join the sealed package (`rhoella/rhoella#242`): `tools/bake_bcp47_keywords.rb` seals the global `data/bcp47-keywords.json` (83,100 bytes) from CLDR 49 `cldr-bcp47/bcp47/*.json` — the 29 `u` extension keywords (`ca` calendar, `co` collation, `nu` number, `tz` timezone, …) and 8 `t` extension keywords (`d0`, `h0`, `i0`, `k0`, `m0`, `s0`, `t0`, `x0`), 1,080 values (each keyword and value carrying its description and optional alias/since/deprecated/value_type/preferred/iana/region). `tools/bake_subdivision_zone_aliases.rb` seals the global `data/subdivision-zone-aliases.json` (10,762 bytes) from cldr-core supplemental `aliases.json` — the 147 `subdivisionAlias` entries (`cn11` → `cnbj`; `lud` → `lucl ludi lurd luvd luwi`; deprecated 120 / overlong 27) and the 41 flat `zoneAlias` ids (`Africa/Timbuktu` → `Africa/Bamako`, `America/Montreal` → `America/Toronto`, `CST6CDT` → `America/Chicago`, `SystemV/PST8` → …).

`verify_cldr` confirms 1,132 artifacts against the seal; the delta adds 2 artifacts against v0.2.35.

## [v0.2.35](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.35) — 2026-12-18

The **emoji annotations** join the sealed package (`rhoella/rhoella#239`): `tools/bake_annotations.rb` seals the per-locale family `data/annotations/<locale>.json` (78 locales, 138,598 entries) plus the family index `data/annotations/manifest.json` from CLDR 49 `cldr-annotations-full` — the per-locale emoji annotation tables, each entry carrying the `default` search keywords and/or the `tts` name (`😀` → cheerful/cheery/face/grin/… + `grinning face`), 65 complete 1,975-entry maps and 13 partial override maps (`en-AU` 310, `en-001` 492, `de-CH` 188, `es-419` 1,405, …). The derived annotations (`cldr-annotations-derived-full`) are out of scope.

`verify_cldr` confirms 1,130 artifacts against the seal; the delta adds 79 artifacts against v0.2.34.

## [v0.2.34](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.34) — 2026-12-18

The **grammatical features** join the sealed package (`rhoella/rhoella#236`): `tools/bake_grammatical_features.rb` seals the global `data/grammatical-features.json` (10,928 bytes) from cldr-core supplemental `grammaticalFeatures.json` (`grammaticalData`) and `gender.json` (`personList`) — the 61 nominal-target locale records (49 with `grammatical_case` / `grammatical_gender` / `grammatical_definiteness` value lists, the `units` scope restricted lists included; 12 locales listed with no features), the three grammatical derivation records (`und` root, `de`, `fr`: `derive_compound` gender rules and `derive_component` plural/case rules per compound structure) and the 55-locale person-list gender policy (`neutral` 28, `mixedNeutral` 2, `maleTaints` 25).

`verify_cldr` confirms 1,051 artifacts against the seal; the delta adds 1 artifact against v0.2.33.

## [v0.2.33](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.33) — 2026-12-18

The **language matching** data joins the sealed package (`rhoella/rhoella#233`): `tools/bake_language_matching.rb` seals the global `data/language-matching.json` (24,884 bytes) from cldr-core supplemental `languageMatching.json` (`written-new`) — the 381 `languageMatch` rules (desired → supported + distance; 349 oneway — `nb` → `no` 1, `sh` → `sr` 4, `af` → `en` 20, `en-*-$!enUS` → `en-*-GB` 3, the `*`/`*-*`/`*-*-*` defaults 80/50/4), the 6 paradigm locales (`en`, `en-GB`, `es`, `es-419`, `pt-BR`, `pt-PT`) and the 4 match variables (`$americas` = 019, `$cnsar` = HK+MO, `$enUS` = AS+CA+GU+MH+MP+PH+PR+UM+US+VI, `$maghreb` = MA+DZ+TN+LY+MR+EH) with their expanded region sets (019 → 64 regions incl. 419; 009 → 053 054 057 061 QO → …).

`verify_cldr` confirms 1,050 artifacts against the seal; the delta adds 1 artifact against v0.2.32.

## [v0.2.32](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.32) — 2026-12-18

The **character fallbacks** join the sealed package (`rhoella/rhoella#230`): `tools/bake_character_fallbacks.rb` seals the global `data/character-fallbacks.json` (2,940 bytes) from cldr-core supplemental `characterFallbacks.json` — the 169 code points mapped to their ordered substitute strings (179 substitutes: 160 single, 8 pairs, 1 triple; `U+00AD` → `-`, `U+2019` → `'`, `U+2015` → `—` then `-`, `U+00A9` → `(C)`, `U+058F` → `AMD`, `U+FF9E` → `゛`, `U+3000` → two spaces).

`verify_cldr` confirms 1,049 artifacts against the seal; the delta adds 1 artifact against v0.2.31.

## [v0.2.31](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.31) — 2026-12-18

The **subdivision containment** joins the sealed package (`rhoella/rhoella#227`): `tools/bake_subdivision_containment.rb` seals the global `data/subdivision-containment.json` (39,934 bytes) from cldr-core supplemental `subdivisionContainment.json` — the 413 container codes (200 upper-case region codes and 213 lower-case subdivision containers) mapped to their contained subdivision codes: 5,046 subdivisions in all, each in exactly one container — the region level (`US` → 57 subdivisions; `GB` → `gbeng gbnir gbsct gbwls`) and the nested cases (`AZ` → `aznx`; `aznx` → `azbab azcul azkan aznv azord azsad azsah azsar`; `BD` → `bda` … `bdh` → `bd01` …).

`verify_cldr` confirms 1,048 artifacts against the seal; the delta adds 1 artifact against v0.2.30.

## [v0.2.30](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.30) — 2026-12-18

The **Windows time zone mapping** joins the sealed package (`rhoella/rhoella#224`): `tools/bake_windows_zones.rb` seals the global `data/windows-zones.json` (18,009 bytes) from cldr-core supplemental `windowsZones.json` — the 142 Windows zone names mapped to IANA time zone ids per territory: 505 entries — the `001` default for every zone (`Eastern Standard Time` → `America/New_York`), the territory overrides (`Eastern Standard Time` / `CA` → `America/Toronto America/Iqaluit`, `US` → `America/New_York America/Detroit …`, `BS` → `America/Nassau`), the `ZZ` unknown-region entries (27 zones) and the 43 multi-id entries whose type carries several space-separated IANA ids (`Alaskan Standard Time` / `US` → `America/Anchorage America/Juneau …`). Every one of the 445 IANA ids maps back to exactly one Windows zone name.

`verify_cldr` confirms 1,047 artifacts against the seal; the delta adds 1 artifact against v0.2.29.

## [v0.2.29](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.29) — 2026-12-18

The **territory containment** joins the sealed package (`rhoella/rhoella#221`): `tools/bake_territory_containment.rb` seals the global `data/territory-containment.json` (3,855 bytes) from cldr-core supplemental `territoryContainment.json` — the 35 container records (`001` World → `019 002 150 142 009`; `019` Americas → `021 013 029 005`; `021` Northern America → `BM CA GL PM US`; …) with the six grouping containers marked `is_grouping` (`003` North America, `202` Sub-Saharan Africa, `419` Latin America and the Caribbean, `EU`, `EZ`, `UN`) and the two status channels: the status-grouping child lists (`001` → `EU EZ UN`, `002` → `202`, `019` → `003 419`) and the status-deprecated child lists (`001` → `QU`, `017` → `ZR`, `029` → `AN`, `035` → `BU TP`, `039` → `CS YU`, `145` → `NT YD`, `151` → `SU`, `155` → `DD FX`).

`verify_cldr` confirms 1,046 artifacts against the seal; the delta adds 1 artifact against v0.2.28.

## [v0.2.28](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.28) — 2026-12-17

The **numbering systems** join the sealed package (`rhoella/rhoella#218`): `tools/bake_numbering_systems.rb` seals the global `data/numbering-systems.json` (19,281 bytes) from cldr-core supplemental `numberingSystems.json` — the 97-system registry: 78 numeric (a 10-character `digits` string: `latn` → `0123456789`, `arab` → `٠١٢٣٤٥٦٧٨٩`, the astral-plane systems `adlm`, `ahom`, `bhks`, …) and 19 algorithmic (an RBNF `rules` reference: `roman` → `roman-upper`, `hans` → `zh/SpelloutRules/spellout-cardinal`, `armn` → `armenian-upper`) — plus the per-baked-locale record from `cldr-numbers-full`: the `default_numbering_system` (`bn` → `beng`, `fa` → `arabext`, `mr` → `deva`, `my` → `mymr`; all others `latn`) and the `other_numbering_systems` map (`native` on every locale; `traditional` for `ja`, `zh`, `zh-Hant`, `el`, `he`, `hy`, `ka`, `ta`; `finance` for `ja`, `zh`, `zh-Hant` — `zh` native `hanidec`, traditional `hans`, finance `hansfin`; `ja` native `latn`, traditional `jpan`, finance `jpanfin`), resolved through the subtag ladder (`en-US` → `en`, recorded in `inherited_from`).

`verify_cldr` confirms 1,045 artifacts against the seal; the delta adds 1 artifact against v0.2.27.

## [v0.2.27](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.27) — 2026-12-17

The **locale aliases** join the sealed package (`rhoella/rhoella#215`): `tools/bake_locale_aliases.rb` seals the global `data/locale-aliases.json` (70,351 bytes) from cldr-core supplemental `aliases.json` — the CLDR alias tables preprocessed per TR35 Annex C into the 813 ordered Alias Rules (multimap `type`/`repl` field sets over language/script/territory/variant: `iw` → `he`, `sh` → `sr-Latn`, `zh-guoyu` → `zh`, script `Qaai` → `Zinh`, `UK` → `GB`, the 23 multi-replacement territories like `SU` → `RU AM AZ …` as a replacement set, `heploc` → `alalc97`) and the 27 BCP47 legacy rules (the invalid-id languageAlias types — `i-mingo` → `see-x-i-mingo`, `zh-cmn-Hans` → `zh-Hans`, `no-bok` → `nb`, `en-GB-oed` → `en-GB-oxendict`). The alpha-3 territory types are discarded per TR35.

`verify_cldr` confirms 1,044 artifacts against the seal; the delta adds 1 artifact against v0.2.26.

## [v0.2.26](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.26) — 2026-12-17

The **measurement data** join the sealed package (`rhoella/rhoella#212`): `tools/bake_measurement_data.rb` seals the global `data/measurement-data.json` (13,400 bytes) from cldr-core supplemental `measurementData.json` — per baked locale (96) the territory-resolved record `{region, measurement_system, temperature_system, paper_size}`: the measurementSystem table (001 metric, GB UK, LR US, MM UK, US US), the temperature-category overrides (BS/BZ/KY/PR/PW US, LR/MM metric) and the paperSize table (001 A4, the US-Letter territories). `en` → US / US / US-Letter; `en-GB` → UK / UK / A4; `en-001` → metric / metric / A4; `en-CA` → metric / metric / US-Letter; `my` → MM: UK / metric / A4 (the temperature override).

`verify_cldr` confirms 1,043 artifacts against the seal; the delta adds 1 artifact against v0.2.25.

## [v0.2.25](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.25) — 2026-12-17

The **likely subtags** join the sealed package (`rhoella/rhoella#209`): `tools/bake_likely_subtags.rb` seals the global `data/likely-subtags.json` (159,315 bytes) from cldr-core supplemental `likelySubtags.json` — 7,868 partial locale ids mapped to their most likely full `lang-Script-Region` form (`en` → `en-Latn-US`, `zh-TW` → `zh-Hant-TW`, `und-Arab-AF` → `fa-Arab-AF`), the table behind TR35's Add Likely Subtags (maximize) and Remove Likely Subtags (minimize) operations.

`verify_cldr` confirms 1,042 artifacts against the seal; the delta adds 1 artifact against v0.2.24.

## [v0.2.24](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.24) — 2026-12-17

The **parent locales** join the sealed package (`rhoella/rhoella#206`): `tools/bake_parent_locales.rb` seals the global `data/parent-locales.json` (98,025 bytes) from cldr-core supplemental `parentLocales.json` + `likelySubtags.json` — the main-component `parent_locale` overrides (198 entries: `en-AU` → `en-001`, `pt-AO` → `pt-PT`, `es-AR` → `es-419`, `hi-Latn` → `en-IN`, `zh-Hant` → `und`, `zh-Hant-MO` → `zh-Hant-HK`, `nb`/`nn`/`no-NO` → `no`), the collation-component overrides (5 entries: `yue` → `zh-Hant`, `yue-CN` → `zh-Hans`, …), the `nonlikely_script` rule (normalized root → `und`) and the base-language `likely_scripts` map (7,284 languages, derived from the language-only `likelySubtags` entries) that the rule consults.

`verify_cldr` confirms 1,041 artifacts against the seal; the delta adds 1 artifact against v0.2.23.

## [v0.2.23](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.23) — 2026-12-17

The **unit preferences** join the sealed package (`rhoella/rhoella#202`): `tools/bake_unit_preferences.rb` seals the global `data/unit-preferences.json` (226,717 bytes) from cldr-core supplemental `unitPreferenceData.json` — per baked locale (96) the territory's resolved record `{category => {usage => ranked unit list}}` (15 categories, 41 category-usage pairs; the region resolved like `weekData`: explicit region subtag → likelySubtags region → `001`, with the `001` default where the region has no entry). Each ranked entry is `{"unit": …}` plus the `geq` threshold where CLDR carries one (in the listed unit). `en` length default → mile, foot, inch; `en` road → mile (geq 0.5), foot (geq 100), foot (geq 10), foot; `en-001` length default → kilometer, meter, centimeter; `fr-CA` person-height → foot-and-inch (geq 3), inch; `ja` temperature → celsius.

`verify_cldr` confirms 1,040 artifacts against the seal; the delta adds 1 artifact against v0.2.22.

## [v0.2.22](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.22) — 2026-12-17

The **day-period rules** join the sealed package (`rhoella/rhoella#199`): `tools/bake_day_periods.rb` seals the global `data/day-period-rules.json` from cldr-core supplemental `dayPeriods.json` — per CLDR locale (89 language-level keys: `hi-Latn`, `und`, `no` included), the `format` and `selection` rule tables (the variable periods with `from`/`before` intervals, midnight-spanning ones like `night1` `from: "22:00"`, `before: "04:00"`, plus the fixed `at` points `noon` 12:00 and `midnight` 00:00). The bake validates every rule shape and the exact 24-hour coverage (each minute of the day covered once with the wrap handled): `en` morning1 [00:00,12:00), afternoon1 [12:00,18:00), evening1 [18:00,21:00), night1 [21:00,24:00), noon at 12:00, midnight at 00:00; `ja` has night1/night2 plus a 04:00 morning1 start; `de` has morning1/morning2 and afternoon1/afternoon2; `es` evening1 [12:00,20:00).

`verify_cldr` confirms 1,039 artifacts against the seal; the delta adds 1 artifact against v0.2.21.

## [v0.2.21](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.21) — 2026-12-17

The **supplemental calendar vocabulary** joins the sealed package (`rhoella/rhoella#196`): `tools/bake_calendar_preferences.rb` seals the global `data/calendar-preferences.json` from cldr-core supplemental `calendarPreferenceData.json` — per baked locale (96) the territory's ordered list of commonly used calendars, the territory resolved like `weekData` (explicit region subtag → likelySubtags region → `001`): `ja` → gregorian, japanese; `th` → buddhist, gregorian; `zh-Hant` → gregorian, roc, chinese; `fa` → persian, gregorian, …; `en` → gregorian. `tools/bake_time_data.rb` seals the global `data/time-data.json` from cldr-core supplemental `timeData.json` — per baked locale the record `{"preferred": …, "allowed": […]}`: the hour-cycle preference (`preferred` ∈ H/h — the `j` symbol; `allowed` the tokens in preference order — the `C` selection order), resolved through the locale-ID override (`language-region` with the effective region: `fr-CA`, `it-CH`, `en-001`, `hi-IN` …), then the region's entry, then `001`: `en` h [h, hb, H, hB]; `en-GB` H [H, h, hb, hB]; `ja` H [H, K, h]; `fr` H [H, hB]; `es` H [H, h, hB, hb] (the `es-ES` override); `hi` h [hB, h, H]; `en-150` the `001` default H [H, h].

`verify_cldr` confirms 1,038 artifacts against the seal; the delta adds 2 artifacts against v0.2.20.

## [v0.2.20](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.20) — 2026-12-16

The **currency fraction metadata** joins the sealed package (`rhoella/rhoella#193`): `tools/bake_currency_fractions.rb` seals the global `data/currency-fractions.json` from cldr-core supplemental `currencyData.json` (`fractions`) — the `default` record (digits 2, rounding 0, cash_digits 2, cash_rounding 0) and the 75 listed ISO-4217 codes, each resolved with TR35's defaults applied: `digits` (the decimal-digits count), `rounding` (the rounding increment in units of 10^-digits), `cash_digits` (`_cashDigits` falling to `digits`) and `cash_rounding` (`_cashRounding` falling to `rounding`). `JPY` 0/0/0/0, `BHD` 3/0/3/0, `CLF` 4/0/4/0, `CAD` 2/0/2/5, `DKK` 2/0/2/50, `MRU` 2/0/2/20, `HUF` 0/0/0/5, `AMD` 2/0/0/0; a code the table does not list (`USD`, `EUR`) takes the `default` record.

`verify_cldr` confirms 1,036 artifacts against the seal; the delta adds 1 artifact against v0.2.19.

## [v0.2.19](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.19) — 2026-12-16

The **week data vocabulary** joins the sealed package (`rhoella/rhoella#190`): `tools/bake_week_data.rb` seals the global `data/week-data.json` from cldr-core supplemental `weekData.json` (`firstDay`/`minDays`/`weekendStart`/`weekendEnd` — territory-keyed, default `001` — and the language-keyed `weekOfPreference`, default `und`), resolving the territory tables per baked locale through the locale's region (explicit region subtag → likelySubtags region → `001`) and the preference order through the subtag ladder (locale → language → `und`). Each of the 96 baked locale records carries `region` (`en` → `US`, `zh-Hant` → `TW`, `es-419` → `419`, `eo` → `001`), `first_day`, `min_days` (integer), `weekend_start`, `weekend_end` and `week_of_preference` — e.g. `en` sun/1/sat–sun, `en-GB` mon/4, `ar` sat/fri–sat, `en-IN` sun/sun–sun, `fa` sat/fri–fri.

`verify_cldr` confirms 1,035 artifacts against the seal; the delta adds 1 artifact against v0.2.18.

## [v0.2.18](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.18) — 2026-12-16

The **plural-ranges vocabulary** joins the sealed package (`rhoella/rhoella#187`): `tools/bake_plural_ranges.rb` seals the global `data/plural-ranges.json` from cldr-core supplemental `pluralRanges.json` (`supplemental.plurals`) — the TR35 `<start, end>` plural-category pair table for range phrasing ("1–2 days" vs "1–5 days" vs "3–5 days"), the CLDR keys `pluralRange-start-X-end-Y` folded to `X+Y`. All 92 CLDR language-level locales are baked as-is (447 pairs; the subtag ladder resolves 92 of the 96 baked locales — `bo`, `eo`, `mt` and `xh` carry no table). A pair the table omits falls to the TR35 default: the end category.

`verify_cldr` confirms 1,034 artifacts against the seal; the delta adds 1 artifact against v0.2.17.

## [v0.2.17](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.17) — 2026-12-16

The **time zone names vocabulary** joins the sealed package (`rhoella/rhoella#184`): `tools/bake_time_zones.rb` seals `data/time-zones/<locale>.json` (96 locales, from cldr-dates-full `timeZoneNames.json`) — the locale's format templates (`hour_format`, `gmt_format`, `gmt_unknown_format`, `dual_offset_format`, `region_format`, `region_format_daylight`, `region_format_standard`, `fallback_format`; the `-alt-utc` variants dropped), the metazone names (`metazones`: per metazone long/short × generic/standard/daylight; CLDR's coverage varies per locale — up to 155 metazones, `bo` carries none and `mt` six), and the zone table (`zones`: slash-joined zone ids → `exemplar_city` plus any explicit names — CLDR 49 carries explicit zone names only for `Etc/UTC`; the `-alt-` keys stripped) — plus the global `data/time-zone-metazones.json`, the derived current zone → metazone mapping from cldr-core supplemental `metaZones.json` (`metazoneInfo`: the last open-ended `usesMetazone` per zone — 415 zones; `Antarctica/Palmer`, `Asia/Amman`, `Asia/Damascus` and `Pacific/Bougainville` end their history and have no current metazone).

`verify_cldr` confirms 1,033 artifacts against the seal; the delta adds 98 artifacts against v0.2.16.

## [v0.2.16](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.16) — 2026-12-16

The **non-gregorian calendars** join the sealed package (`rhoella/rhoella#169`): each `calendars/<locale>.json` now carries seventeen calendar symbol tables — `gregorian` plus `buddhist`, `chinese`, `coptic`, `dangi`, `ethiopic`, `ethiopic-amete-alem`, `hebrew`, `indian`, `islamic`, `islamic-civil`, `islamic-rgsa`, `islamic-tbla`, `islamic-umalqura`, `japanese`, `persian` and `roc` — each with the existing table shape (months wide/abbreviated, days wide/abbreviated, dayPeriods wide, quarters wide/abbreviated, eras wide/abbreviated/narrow, the `-alt-variant` era keys stripped). `tools/bake_cldr.rb` reads the per-calendar `cldr-cal-*-full` packages through the same inheritance ladder as gregorian (a locale inherits every calendar from the same ladder head); all 96 locales carry all seventeen calendars and the existing `gregorian` table stays byte-identical.

`verify_cldr` confirms 935 artifacts against the seal; the delta records the widened calendars artifacts against v0.2.15.

## [v0.2.15](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.15) — 2026-12-15

The units artifacts carry the **composed-unit vocabulary** (`rhoella/rhoella#168`): beside `forms` and `compound`, each `units/<locale>.json` now seals `duration_patterns` (the TR35 `durationUnit` patterns — `hm` → “h:mm”, `hms` → “h:mm:ss”, `ms` → “m:ss”) and `coordinate_unit` (per form `long`/`short`/`narrow`: the `displayName` “cardinal direction”/“direction” and the four direction templates `east`/`north`/`south`/`west` — en “{0} east”, ja “東経{0}”). The mixed-unit composition itself composes over the unit listPattern width variants already baked in `list-patterns.json` (TR35 Unit Sequences); all 96 locales carry all three duration types and all three coordinate forms; the existing `forms`/`compound` stay byte-identical.

`verify_cldr` confirms 935 artifacts against the seal; the delta records the widened units artifacts against v0.2.14.

## [v0.2.14](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.14) — 2026-12-15

The display-names artifacts widen with the **setting vocabulary** (`rhoella/rhoella#171`): beside `languages`/`scripts`/`territories`, each `display-names/<locale>.json` now carries `keys` (the BCP 47 extension-key names — “calendar” → “Calendar”), `types` (the per-key value names — `calendar.buddhist` → “Buddhist Calendar”, CLDR’s `_core` alt sub-maps stripped, the same plain-key discipline as the eras), and `code_patterns` (`language` → “Language: {0}”, fr “langue : {0}” — the `{0}` stays the host’s to fill). The extraction reads `localeDisplayNames.json` for the three tables; the existing three stay byte-identical.

`verify_cldr` confirms 935 artifacts against the seal; the delta records the widened display-names artifacts against v0.2.13.

## [v0.2.13](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.13) — 2026-12-15

The list patterns carry the **width variants** (`rhoella/rhoella#167`): `list-patterns.json` gains `standard-short`, `standard-narrow`, `or-short`, `or-narrow`, `unit-short`, and `unit-narrow` beside the three base types — `tools/bake_cldr.rb`'s `LIST_TYPES` widens to CLDR's nine `listPattern-type-*` tables, and every one of the 96 locales carries all nine (CLDR's inheritance fills them). `"{0}, & {1}"` (en standard-short), `"{0}、{1}"` (ja standard-short — the corner comma stays), the narrow joins and everything else travel verbatim.

The bake pipeline ran byte-stable end to end: every family re-baked in order reproduced the released tree, with `list-patterns.json` the only data movement. `verify_cldr` confirms 935 artifacts against the seal.

## [v0.2.12](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.12) — 2026-12-15

The **date interval formats** family joins the package (`rhoella/rhoella#166`): `tools/bake_date_intervals.rb` seals `data/date-intervals/<locale>.json` (96 locales) from `cldr-dates-full`'s `dateTimeFormats.intervalFormats` — the skeleton-keyed greatest-difference maps (`"yMMMd"` → `{"d": "MMM d – d, y", "M": "MMM d – MMM d, y", "y": …}`), the locale's `intervalFormatFallback` template (`"{0} – {1}"`, ja `"{0}～{1}"`) rising to the artifact's `fallback` key, and `intervalFormatRanges` (the numeric/mixed/non-numeric selection metadata) as `ranges`. The `{0}`/`{1}` placeholders stay the host's to fill (the number-boundary law's sibling); fr's narrow spaces and the en-dash bytes travel verbatim.

`verify_cldr` confirms 935 artifacts against the seal; the delta records +97 artifacts against v0.2.11.

## [v0.2.11](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.11) — 2026-12-13

The calendar and number families **complete**. The per-locale `calendars/<locale>.json` gains **quarters** (format wide/abbreviated: "1st quarter" / "Q1") and **eras** (wide/abbreviated/narrow: "Before Christ"/"BC"/"B" — the plain keys; the `-alt-variant` forms stay out) — the same compact-discipline widening the months/days contexts use, read by the same `calendar_symbols` table (no accessor change). The `number-symbols.json` records gain **`percent_pattern`** ("#,##0%" — fr's narrow-space form included) and **`currency_pattern`** ("¤#,##0.00" / fr's suffix "#,##0.00 ¤") — the standard patterns from `numbers.json`, completing the plurimath migration's reader surface (rhoella-cldr#1); the `¤` placeholder stays the host's to fill (the number-boundary law's sibling).

`verify_cldr` confirms 838 artifacts against the seal; the bake pipeline is byte-stable end to end (every family bake re-run in order reproduces the released tree).

## [v0.2.10](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.10) — 2026-12-13

The per-locale **relative-date vocabulary** joins the sealed package: field display names ("day" / "jour"), the exact relatives ("today" / "yesterday" / "tomorrow" — fr reaches ±2 with "avant-hier" and "après-demain"), and the future/past relative-time patterns ("in {0} days" / "{0} days ago", per plural category) — baked from CLDR 49 `cldr-dates-full/main/<locale>/dateFields.json` into `data/date-fields/<locale>.json` for all 96 locales (the kept fields: year, quarter, month, week, day, weekday, hour, minute, second; the width variants and the weekday-name/zone entries stay out), sealed like every family and read by all four legs via `date_field_name` / `relative_date` / `relative_time_pattern`. The `{0}` stays the host's to fill — the number-boundary law's sibling.

`tools/bake_date_fields.rb` is the same offline discipline as every bake; the delta vs v0.2.9 is +97 artifacts, and `verify_cldr` confirms 838 artifacts against the seal.

## [v0.2.9](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.9) — 2026-12-13

The per-locale **gregorian date/time format patterns** join the sealed package: the twelve standard patterns (date / time / datetime × full/long/medium/short) and the `availableFormats` skeleton map ("yMd" → "M/d/y" — ICU's skeleton API surface) — baked from CLDR 49 `cldr-dates-full/main/<locale>/ca-gregorian.json` into `data/date-formats/<locale>.json` for all 96 locales (the subtag ladder resolves inherited locales through `inherited_from`), sealed like every family and read by all four legs via `date_pattern(locale, kind:, format:)` / `date_skeleton(locale, skeleton)`. A datetime pattern composes date and time through `{1}`/`{0}` — the placeholders stay the host's to fill (the number-boundary law's sibling).

`tools/bake_date_formats.rb` is the same offline discipline as every bake; the delta vs v0.2.8 is +97 artifacts, and `verify_cldr` confirms 741 artifacts against the seal.

## [v0.2.8](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.8) — 2026-12-13

The per-locale **currency vocabulary** joins the sealed package: display names, standard and narrow symbols, and the per-plural-category amount patterns composed as `{0} <name>` — baked from CLDR 49 `cldr-numbers-full/main/<locale>/currencies.json` into `data/currencies/<locale>.json` for all 96 locales (306 ISO-4217 codes each; the subtag ladder resolves inherited locales through `inherited_from`), sealed like every family and read by all four legs via `currency_name` / `currency_symbol` / `currency_pattern`. The `{0}` stays the host's to fill — the plurimath boundary (rhoella#36), the same contract as the units family.

`tools/bake_currencies.rb` is the same offline discipline as every bake; the delta vs v0.2.7 is +97 artifacts (96 locale files + the family manifest), and `verify_cldr` confirms 644 artifacts against the seal.

## [v0.2.7](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.7) — 2026-12-09

The per-locale **CLDR delimiters** join the sealed package: quotationStart/End and alternateQuotationStart/End (snake_case) — baked from CLDR 49 `cldr-misc-full/main/<locale>/delimiters.json` into `data/delimiters/<locale>.json` for all 96 locales (the subtag ladder resolves inherited locales through `inherited_from`), sealed like every family and read by all four legs' loaders via `Cldr.delimiters(locale)` (rhoella#93's follow-up: the punctuation profiles' quotes basis now reads from the seal).

`tools/bake_delimiters.rb` is the same offline discipline as every bake; the delta vs v0.2.6 is +97 artifacts (96 locale files + the family manifest), and `verify_cldr` confirms 547 artifacts against the seal.

Consumers: rhoella ≥ 0.3.9 (`Rhoella.delimiters`), the ports' readers in the same wave.

## [v0.2.6](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.6) — 2026-12-07

Metadata only. The gemspec declares its URIs and sets `rubygems_mfa_required` — a stolen API key can no longer push or yank the data gem; the OIDC trusted-publishing releases are unaffected.

No data change: the delta's base advances to v0.2.5 and records zero added, removed, or changed artifacts. All 450 artifacts verify against the manifest.

**Full Changelog**: https://github.com/rhoella/rhoella-cldr/compare/v0.2.5...v0.2.6



## Data delta vs v0.2.5

- Locales: no change (the baked set is unchanged).

_Data releases are behaviour releases: a changed baked set changes consumer fallback behaviour (rhoella#33). The machine-readable delta ships in the package as `delta.json` — assert your fallback assumptions against it in specs._

## [v0.2.5](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.5) — 2026-12-07

The per-locale units vocabulary, sealed: `units/<locale>.json` for the 96-locale set — unit display names and per-plural-category patterns in long, short and narrow forms, plus the `per` / `times` / `power2` / `power3` compounds. Baked from CLDR 49.0.0; 97 artifacts added, no locales added or removed. The manifest seal covers them as usual.

The Rust wrapper's embedded table now compiles on Windows: `rust/build.rs` writes `include_bytes!` paths as escaped string literals and normalizes the manifest keys to `/` separators, so a Windows build no longer mis-reads backslashes as escapes.

**Full Changelog**: https://github.com/rhoella/rhoella-cldr/compare/v0.2.4...v0.2.5



## Data delta vs v0.2.4

- Locales: no change (the baked set is unchanged).
- Artifacts added: units/af.json, units/ar.json, units/az.json, units/be.json, units/bg.json, units/bn.json, units/bo.json, units/bs.json, units/ca.json, units/cs.json, units/cy.json, units/da.json, units/de-AT.json, units/de-CH.json, units/de.json, units/el.json, units/en-001.json, units/en-150.json, units/en-AU.json, units/en-CA.json, units/en-GB.json, units/en-IE.json, units/en-IN.json, units/en-NZ.json, units/en-SG.json, units/en-US.json, units/en-ZA.json, units/en.json, units/eo.json, units/es-419.json, units/es-AR.json, units/es-CO.json, units/es-MX.json, units/es-US.json, units/es.json, units/et.json, units/eu.json, units/fa.json, units/fi.json, units/fil.json, units/fr-BE.json, units/fr-CA.json, units/fr-CH.json, units/fr.json, units/ga.json, units/gl.json, units/gu.json, units/he.json, units/hi.json, units/hr.json, units/hu.json, units/hy.json, units/id.json, units/is.json, units/it-CH.json, units/it.json, units/ja.json, units/ka.json, units/kk.json, units/km.json, units/kn.json, units/ko.json, units/lo.json, units/lt.json, units/lv.json, units/manifest.json, units/mk.json, units/mr.json, units/ms.json, units/mt.json, units/my.json, units/nb.json, units/nl-BE.json, units/nl.json, units/pl.json, units/pt-PT.json, units/pt.json, units/ro.json, units/ru.json, units/sk.json, units/sl.json, units/sq.json, units/sr-Cyrl-ME.json, units/sr-Latn-ME.json, units/sr.json, units/sv.json, units/sw.json, units/ta.json, units/th.json, units/tr.json, units/uk.json, units/ur.json, units/vi.json, units/xh.json, units/zh-Hant.json, units/zh.json, units/zu.json

_Data releases are behaviour releases: a changed baked set changes consumer fallback behaviour (rhoella#33). The machine-readable delta ships in the package as `delta.json` — assert your fallback assumptions against it in specs._

## [v0.2.4](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.4) — 2026-12-04

Bakes CLDR 49.0.0 per-locale display names (languages, scripts and territories) from cldr-localenames-full as sealed `data/display-names/<locale>.json` artifacts for 96 locales, with the manifest seal and delta. This is the data release behind rhoella#39; all four legs expose `display_name(code, locale:, kind:)` with JSON-equal oracles. No changes to plural rules, RBNF, calendars, list patterns, number symbols or collation.

## Data delta vs v0.2.3

- Locales: no change (the baked set is unchanged).
- Artifacts added: display-names/af.json, display-names/ar.json, display-names/az.json, display-names/be.json, display-names/bg.json, display-names/bn.json, display-names/bo.json, display-names/bs.json, display-names/ca.json, display-names/cs.json, display-names/cy.json, display-names/da.json, display-names/de-AT.json, display-names/de-CH.json, display-names/de.json, display-names/el.json, display-names/en-001.json, display-names/en-150.json, display-names/en-AU.json, display-names/en-CA.json, display-names/en-GB.json, display-names/en-IE.json, display-names/en-IN.json, display-names/en-NZ.json, display-names/en-SG.json, display-names/en-US.json, display-names/en-ZA.json, display-names/en.json, display-names/eo.json, display-names/es-419.json, display-names/es-AR.json, display-names/es-CO.json, display-names/es-MX.json, display-names/es-US.json, display-names/es.json, display-names/et.json, display-names/eu.json, display-names/fa.json, display-names/fi.json, display-names/fil.json, display-names/fr-BE.json, display-names/fr-CA.json, display-names/fr-CH.json, display-names/fr.json, display-names/ga.json, display-names/gl.json, display-names/gu.json, display-names/he.json, display-names/hi.json, display-names/hr.json, display-names/hu.json, display-names/hy.json, display-names/id.json, display-names/is.json, display-names/it-CH.json, display-names/it.json, display-names/ja.json, display-names/ka.json, display-names/kk.json, display-names/km.json, display-names/kn.json, display-names/ko.json, display-names/lo.json, display-names/lt.json, display-names/lv.json, display-names/manifest.json, display-names/mk.json, display-names/mr.json, display-names/ms.json, display-names/mt.json, display-names/my.json, display-names/nb.json, display-names/nl-BE.json, display-names/nl.json, display-names/pl.json, display-names/pt-PT.json, display-names/pt.json, display-names/ro.json, display-names/ru.json, display-names/sk.json, display-names/sl.json, display-names/sq.json, display-names/sr-Cyrl-ME.json, display-names/sr-Latn-ME.json, display-names/sr.json, display-names/sv.json, display-names/sw.json, display-names/ta.json, display-names/th.json, display-names/tr.json, display-names/uk.json, display-names/ur.json, display-names/vi.json, display-names/xh.json, display-names/zh-Hant.json, display-names/zh.json, display-names/zu.json

_Data releases are behaviour releases: a changed baked set changes consumer fallback behaviour (rhoella#33). The machine-readable delta ships in the package as `delta.json` — assert your fallback assumptions against it in specs._

## [v0.2.3](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.3) — 2026-12-04

Bakes CLDR 49.0.0 per-locale collation tailorings across the 96-locale set (63 diverging locales + `de-u-co-phonebk`, including `zh` pinyin and `zh-Hant` stroke) as compact sealed delta artifacts (`data/collation/<locale>.json`), verified against ICU across 97 locales / 2,554,495 pairs with 0 disagreements (rhoella/rhoella#38). Also routes offline bake caches through a cross-platform `RhoellaCache` helper (`tools/cache_dir.rb`).

## Data delta vs v0.2.2

- Locales: no change (the baked set is unchanged).
- Artifacts added: collation/af.json, collation/ar.json, collation/az.json, collation/be.json, collation/bg.json, collation/bn.json, collation/bs.json, collation/cs.json, collation/cy.json, collation/da.json, collation/de-u-co-phonebk.json, collation/el.json, collation/eo.json, collation/es-419.json, collation/es-AR.json, collation/es-CO.json, collation/es-MX.json, collation/es-US.json, collation/es.json, collation/et.json, collation/fa.json, collation/fi.json, collation/fil.json, collation/fr-CA.json, collation/gl.json, collation/gu.json, collation/he.json, collation/hi.json, collation/hr.json, collation/hu.json, collation/hy.json, collation/is.json, collation/ja.json, collation/ka.json, collation/kk.json, collation/km.json, collation/kn.json, collation/ko.json, collation/lo.json, collation/lt.json, collation/lv.json, collation/mk.json, collation/mr.json, collation/mt.json, collation/my.json, collation/nb.json, collation/pl.json, collation/ro.json, collation/ru.json, collation/sk.json, collation/sl.json, collation/sq.json, collation/sr-Cyrl-ME.json, collation/sr-Latn-ME.json, collation/sr.json, collation/sv.json, collation/ta.json, collation/th.json, collation/tr.json, collation/uk.json, collation/ur.json, collation/vi.json, collation/zh-Hant.json, collation/zh.json
- Artifacts changed (content): collation/manifest.json, collation/root.json

_Data releases are behaviour releases: a changed baked set changes consumer fallback behaviour (rhoella#33). The machine-readable delta ships in the package as `delta.json` — assert your fallback assumptions against it in specs._

## [v0.2.2](https://github.com/rhoella/rhoella-cldr/releases/tag/v0.2.2) — 2026-12-02

The sealed data package now carries the collation root table (rhoella#27):

- `collation/root.json`: the UCA 16.0.0 allkeys weights (39,407 codepoint/sequence entries), the UCD combining classes (934 entries), and the UCD assigned ranges — the sealed inputs of the UTS#10 comparator whose gate is the normative CollationTest (206,311 pairs, all ordered).
- The collation-local manifest seals into the package manifest (191 artifacts).
- Engines read it through the same seal-verified loader as the CLDR artifacts.


## Data delta vs v0.2.1

- Locales: no change (the baked set is unchanged).
- Artifacts added: collation/manifest.json, collation/root.json

_Data releases are behaviour releases: a changed baked set changes consumer fallback behaviour (rhoella#33). The machine-readable delta ships in the package as `delta.json` — assert your fallback assumptions against it in specs._

