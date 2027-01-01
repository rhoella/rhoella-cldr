# rhoella-cldr

[![OpenSSF Scorecard](https://api.securityscorecards.dev/projects/github.com/rhoella/rhoella-cldr/badge)](https://securityscorecards.dev/viewer/?uri=github.com/rhoella/rhoella-cldr)

The sealed CLDR locale data package for the
[rhoella](https://github.com/rhoella/rhoella) fleet.

**Optional by design.** rhoella itself is pure code — Fluent resolution,
the function registry, the plural evaluator, the RBNF interpreter. Most
consumers never touch locale data. Consumers that use the locale
surfaces (SPELLOUT, ORDINAL, LIST, plural categories, calendar symbols)
install this package next to the engine:

```
gem "rhoella"
gem "rhoella-cldr"
```

Without it, the engine's core Fluent resolution works unchanged and the
locale functions raise `Rhoella::CldrError` naming the remedy: install
the `rhoella-cldr` gem (or set `RHOELLA_CLDR_DATA`, or pass the data
path explicitly).

## What ships

Pure data — no code beyond the `Rhoella::Cldr::Data::PATH` constant and
the verified loaders (the gem's `Rhoella::Cldr::Remote` HTTP loader;
the npm/PyPI wrappers' offline and on-demand loaders), no dependencies.
1,332 artifacts, 92,734,839 bytes of JSON (plus 727 baked binaries),
checksum-sealed, baked from
[unicode-org/cldr-json](https://github.com/unicode-org/cldr-json) at one
pinned release:

| artifact | contents |
|---|---|
| `data/plural-rules.json` | per-locale cardinal + ordinal rule strings, in CLDR evaluation order |
| `data/plural-ranges.json` | the plural-range tables from cldr-core supplemental `pluralRanges.json`: per locale (92 language-level locales), the `<start>+<end>` plural-category pair → result category — the TR35 range-phrasing rule (rhoella/rhoella#187) |
| `data/week-data.json` | the week vocabulary from cldr-core supplemental `weekData.json`: per baked locale the resolved record — `region` (explicit subtag / likelySubtags / `001`), `first_day`, `min_days`, `weekend_start`, `weekend_end` (the territory tables over the `001` default) and `week_of_preference` (the language-keyed designation order) — rhoella/rhoella#190 |
| `data/currency-fractions.json` | the currency fraction metadata from cldr-core supplemental `currencyData.json`: the `default` record and 75 ISO-4217 codes, each resolved to `digits`, `rounding`, `cash_digits` and `cash_rounding` (TR35's defaults applied) — rhoella/rhoella#193 |
| `data/calendar-preferences.json` | the calendar preference data from cldr-core supplemental `calendarPreferenceData.json`: per baked locale the territory's ordered list of commonly used calendars (the territory resolved through explicit region / likelySubtags / `001`) — rhoella/rhoella#196 |
| `data/time-data.json` | the hour-cycle time data from cldr-core supplemental `timeData.json`: per baked locale the `preferred` hour cycle and the `allowed` list in preference order (locale-ID override → region → `001`) — rhoella/rhoella#196 |
| `data/day-period-rules.json` | the day-period rule tables from cldr-core supplemental `dayPeriods.json`: per locale (89 locale keys) the `format` and `selection` tables — the variable `from`/`before` intervals (midnight-spanning allowed) and the fixed `at` points (noon, midnight); the bake validates the exact 24-hour coverage — rhoella/rhoella#199 |
| `data/unit-preferences.json` | the territory unit preferences from cldr-core supplemental `unitPreferenceData.json`: per baked locale the resolved `{category => {usage => ranked unit list}}` record (15 categories, 41 usages; the region resolved through explicit region / likelySubtags / `001`) — rhoella/rhoella#202 |
| `data/unit-conversion.json` | the CLDR 49 unit conversion tables from the CLDR repository's `common/supplemental/units.xml` (an XML-only supplemental): 32 prefixes (SI power10 + IEC power2), 19 unitConstants, 48 quantities (quantity → base unit, `simple` flag) + the reverse `base_units` map, 157 convertUnits (source → base unit, systems, evaluated decimal `factor`/`offset` beside the raw expression, and the one `special` conversion `beaufort`), the unitIdComponents token lists and the deprecated unit/usage aliases — rhoella/rhoella#445 |
| `data/client-coverage.json` | the CLDR 49 client path coverage data (cldr-core/pathCoverage `*.txt`, **Technical Preview**): 551 locale files, 4,968 LDML path rules, 10,159 level tests and 2,270 `%variables` — per locale the `import`, the variable assignments and the ordered level tests (`core`/`basic`/`moderate`/`modern`/`comprehensive`) with the rule `else` level — rhoella/rhoella-cldr#176; see docs/cldr49-migration.md |
| `data/parent-locales.json` | the CLDR parent-locale overrides from cldr-core supplemental `parentLocales.json` + `likelySubtags.json`: the 198 main-component `parent_locale` entries, the 5 collation-component overrides, the `nonlikely_script` rule and the 7,284 base-language `likely_scripts` — rhoella/rhoella#206 |
| `data/likely-subtags.json` | the CLDR likely-subtags table from cldr-core supplemental `likelySubtags.json`: 7,868 partial locale ids → their most likely `lang-Script-Region` form (the TR35 Add/Remove Likely Subtags input) — rhoella/rhoella#209 |
| `data/measurement-data.json` | the measurement vocabulary from cldr-core supplemental `measurementData.json`: per baked locale the territory-resolved record — `measurement_system` (metric/US/UK), `temperature_system` (the category override where CLDR gives one) and `paper_size` (A4/US-Letter) — rhoella/rhoella#212 |
| `data/locale-aliases.json` | the CLDR alias tables from cldr-core supplemental `aliases.json`, preprocessed per TR35 Annex C: the 813 ordered Alias Rules (language/script/territory/variant multimap rules — `iw` → `he`, `sh` → `sr-Latn`, `UK` → `GB`, `SU` → its replacement set, …) and the 27 BCP47 legacy rules — rhoella/rhoella#215 |
| `data/numbering-systems.json` | the numbering-system registry from cldr-core supplemental `numberingSystems.json` (97 systems: 78 numeric with their 10-character `digits`, 19 algorithmic with their RBNF `rules`) and the per-locale record (`default_numbering_system`, `other_numbering_systems`: native/traditional/finance) — rhoella/rhoella#218 |
| `data/territory-containment.json` | the territory containment hierarchy from cldr-core supplemental `territoryContainment.json`: the 35 container records (`contains`; `is_grouping` on the six grouping containers `003`/`202`/`419`/`EU`/`EZ`/`UN`; the `grouping` and `deprecated` status child lists) — rhoella/rhoella#221 |
| `data/windows-zones.json` | the Windows time zone mapping from cldr-core supplemental `windowsZones.json`: the 142 Windows zone names → territory → IANA time zone ids (505 entries; the `001` default for every zone, the territory overrides, the `ZZ` entries and the multi-id types) — rhoella/rhoella#224 |
| `data/subdivision-containment.json` | the subdivision containment hierarchy from cldr-core supplemental `subdivisionContainment.json`: the 413 container codes → contained subdivision codes (5,046 subdivisions; the regions and the nested subdivision containers — `AZ` → `aznx`, `aznx` → `azbab …`) — rhoella/rhoella#227 |
| `data/character-fallbacks.json` | the character fallback data from cldr-core supplemental `characterFallbacks.json`: the 169 code points → ordered substitute strings (`U+00AD` → `-`, `U+2015` → `—` then `-`, `U+00A9` → `(C)`; 179 substitutes) — rhoella/rhoella#230 |
| `data/language-matching.json` | the written language-matching data from cldr-core supplemental `languageMatching.json` (`written-new`): the 381 languageMatch rules (desired → supported + distance; 349 oneway), the 6 paradigm locales and the 4 match variables with their expanded region sets — rhoella/rhoella#233 |
| `data/grammatical-features.json` | the grammatical features from cldr-core supplemental `grammaticalFeatures.json` (`grammaticalData`) and `gender.json`: the 61 nominal-target locale records (`grammatical_case` / `grammatical_gender` / `grammatical_definiteness`, the `units` scope lists), the three derivation records (`und`, `de`, `fr` — `derive_compound` gender and `derive_component` plural/case rules) and the 55-locale person-list gender policy — rhoella/rhoella#236 |
| `data/bcp47-keywords.json` | the BCP 47 extension keyword registry from cldr-bcp47 (`bcp47/*.json`): the 29 `u` and 8 `t` extension keywords (1,080 values — `ca` calendar, `co` collation, `nu` number, `tz` timezone, …), each with its description and optional alias/value_type/since/deprecated and the value table — rhoella/rhoella#242 |
| `data/subdivision-zone-aliases.json` | the subdivision and time zone aliases from cldr-core supplemental `aliases.json`: the 147 `subdivisionAlias` entries (`cn11` → `cnbj`, `lud` → `lucl ludi lurd luvd luwi`) and the 41 flat `zoneAlias` ids (`Africa/Timbuktu` → `Africa/Bamako`, `CST6CDT` → `America/Chicago`, `SystemV/PST8` → …) — rhoella/rhoella#242 |
| `data/calendars/<locale>.json` | one symbol table per baked CLDR calendar — `gregorian` plus the sixteen non-gregorian calendars (`buddhist`, `chinese`, `coptic`, `dangi`, `ethiopic`, `ethiopic-amete-alem`, `hebrew`, `indian`, `islamic`, `islamic-civil`, `islamic-rgsa`, `islamic-tbla`, `islamic-umalqura`, `japanese`, `persian`, `roc`): months (wide/abbreviated), days (wide/abbreviated), dayPeriods (wide), quarters (wide/abbreviated), eras (wide/abbreviated/narrow) |
| `data/rbnf/<locale>.json` | the SpelloutRules and OrdinalRules groups (citation variant), plus `roles` naming each locale's citation cardinal/ordinal ruleset |
| `data/collation/root.json`, `data/collation/<locale>.json` | the UCA 16.0.0 DUCET root table and the CLDR 49 per-locale tailorings (64 diverging locales plus the `de-u-co-phonebk` named variant; `collation/manifest.json` is the family index — cldr-common, rhoella#27) |
| `data/list-patterns.json` | per-locale listPattern standard/or/unit types |
| `data/number-symbols.json` | per-locale number-symbol set: the latn symbols (decimal, group, plusSign, minusSign, percentSign), the DEFAULT numbering-system id, minimumGroupingDigits and the standard decimal, percent and currency format patterns — the plurimath migration's reader surface (rhoella-cldr#1) |
| `data/delimiters/<locale>.json` | per-locale CLDR delimiters — quotationStart/End and alternateQuotationStart/End (snake_case) — the punctuation profiles' quotes basis (rhoella#93) |
| `data/display-names/<locale>.json` | per-locale display names for languages, scripts and territories (cldr-localenames-full), the subtag ladder recorded in `inherited_from` (rhoella#39), plus the CLDR keys/types/code_patterns setting vocabulary, `locale_display_pattern` and the nested-bracket replacement map `nested_bracket_replacement` (rhoella/rhoella-cldr#176) |
| `data/annotations/<locale>.json` | per-locale emoji annotations from cldr-annotations-full (78 baked locales, 138,598 entries): emoji → {`default`: search keywords, `tts`: text-to-speech name} — 65 complete 1,975-entry maps and 13 partial override maps (`en-AU`, `en-001`, `de-CH`, `es-419`, …); `annotations/manifest.json` is the family index — rhoella/rhoella#239 |
| `data/person-names/<locale>.json` | per-locale person-name formats from cldr-person-names-full (95 locales): the `givenFirst` / `surnameFirst` lists, the default `formality` and `length`, the space replacements, the `initial` / `initialSequence` patterns, the `personName` graph (order × length × usage × formality) and `sampleName`; `person-names/manifest.json` is the family index — rhoella/rhoella#245 |
| `data/annotations-derived/<locale>.json` | per-locale derived emoji annotations from cldr-annotations-derived-full (77 baked locales, 167,512 entries): the annotation tables for the derived emoji — skin-tone and gender sequences (`👋🏻` → `waving hand: light skin tone`) — `default` / `tts` per entry; `annotations-derived/manifest.json` is the family index — rhoella/rhoella#251 |
| `data/segmentations.json` | the segmentation metadata from cldr-segments-full (12 locales): the SentenceBreak `standard` suppression lists (abbreviations that do not end a sentence — `en` 151, `de` 241, `es` 164, `fr` 82), the `variables` and the `segment_rules` for the break types — rhoella/rhoella#249 |
| `data/segmentation-rules.json` | the CLDR 49 segmentation rules from the CLDR repository's `common/segments/*.xml` (an XML source; cldr-json sorts rule ids and loses the rule order): the four root rule chains in CLDR source order — grapheme (18 variables, 13 rules), word (22/22), sentence (18/11), line (67/84) — with rule text verbatim except the Unicode 18.0.0 UAX #29 / UAX #14 rule revisions recorded in the `overrides` array (grapheme rule 9.3 = GB9c `\p{InCB=Linker} \p{InCB=Extend}* × \p{InCB=Consonant}` [187-C47]; line rule 12.1 = LB12a `[^ $SP $HY $HH] × $GL` [187-C46], the final UAX text `[^SP HY HH] × GL` in CLDR variable notation — both with the original CLDR text kept in the record; the `Line_Break` values already carry the 18.0.0 reassignment revisions — `docs/unicode18-rules.md`), plus the five locale override sections (`el` sentence `$STerm`, `en-US-POSIX` word `$MidNumLet`/`$MidNum`, `ja` word Hiragana/Ideographic rules 13.3/13.4, `zh` and `zh-Hant` line variables); suppressions stay in `segmentations.json`, the property tables are `unicode-properties.json` — rhoella/rhoella#442, rhoella/rhoella-cldr#177 |
| `data/break-dfa.json` | the Unicode 18.0.0 UAX #14/#29 deterministic-finite-automaton tables (L2/26-135 *Finite automata for line breaking and segmentation*; the PRI #555 review files — PRI closed 2026-10-05, publication into the UCD tree pending, the exact source URLs and per-file sha256/byte/date provenance recorded in `source`): per kind (grapheme 20 symbols / 14 states / 99 transitions, word 24/27/223, sentence 14/13/103, line 72/144/7,592) the symbol definitions verbatim (UnicodeSet sets + string elements, the dictionary fallback symbols, the line shadow symbols), the states (accepting, lookahead, break type — the line lookahead `ZW / CM`, `Mandatory`, word `Letter`/`Number`, sentence `Nonterminated`), the transitions and the `eot_symbol`; the CSS line-break tailorings (`line` normal/loose/cj — 27 mappings) and the Greek sentence tailoring (`sentence` el — 1) — `docs/break-dfa.md` describes the shape and the use for the Rust engine — rhoella/rhoella-cldr#179 |
| `data/unicode-properties.json` | the Unicode Character Database 18.0.0 property tables the CLDR segmentation and transform rules match on (`General_Category` incl. the group unions C/L/LC/M/N/P/S/Z, `Script`, `Block`, `Canonical_Combining_Class`, `East_Asian_Width`, `Grapheme_Cluster_Break`, `Word_Break`, `Sentence_Break`, `Line_Break`, `Indic_Conjunct_Break`, and the binary `Extended_Pictographic`, `Ideographic`, `Cased`, `Case_Ignorable`, `Lowercase`, `Uppercase`, `Soft_Dotted`, `Logical_Order_Exception`): 18 properties, 26,237 sorted inclusive [first, last] ranges with UCD defaults materialized so every property covers U+0000..U+10FFFF exactly once — the source files' `@missing` declarations honored (explicit rows win, then the range defaults: `DerivedLineBreak.txt`'s CJK and emoji-block unassigned ranges default to `ID`, the currency-symbol block to `PR`; `DerivedEastAsianWidth.txt`'s CJK ranges default to `W`; then the global default) — plus `property_aliases` / `value_aliases` (every UCD name and abbreviation) — rhoella/rhoella#442, #445 |
| `data/normalization.json` | the Unicode Character Database 18.0.0 normalization compatibility data for the worker-Ractor NFKC/NFKD path (`tools/bake_normalization.rb`; sources sha256-pinned in `source`): `compatibility_decompositions` — the **3,901** UnicodeData.txt field-5 tagged decompositions (`<font>`, `<compat>`, `<super>`, `<sub>`, `<circle>`, `<wide>`, `<narrow>`, `<small>`, `<vertical>`, `<square>`, `<fraction>`, `<noBreak>`, `<initial>`, `<medial>`, `<final>`, `<isolated>`), the raw one-step `U+XXXX` → `U+XXXX` list (every code point whose full NFKD differs from its full NFD; a target may itself be a compatibility or canonical decomposition entry — the consumer expands recursively with the canonical NFD table, Hangul algorithmically, then canonical ordering) — and `composition_exclusions` — the **1,120** `Full_Composition_Exclusion` code points of DerivedNormalizationProps.txt (UAX #15 composition exclusions: script-specific, singleton and non-starter) — `docs/normalization.md` — rhoella/rhoella#470 |
| `data/casing.json` | the Unicode Character Database 18.0.0 case-mapping data for `case_map` (`tools/bake_casing.rb`; three sha256-pinned UCD sources in `source`): `simple` — the UnicodeData.txt fields 12–14 maps (**1,525** upper, **1,508** lower, **1,529** title; the 50 title self-maps carried verbatim); `special` — every SpecialCasing.txt entry (**120**: 104 unconditional + 16 conditional/language — `lt` 7, `tr` 4, `az` 4; Final_Sigma, After_Soft_Dotted, More_Above, After_I, Not_Before_Dot; lower/title/upper as `U+XXXX` lists, an empty list a deletion); `folding` — the **1,606** default (C+F) entries and the **2** Turkic (T) entries — `docs/casing.md` — rhoella/rhoella#495 |
| `data/script-metadata.json` | the CLDR 49 script metadata from cldr-core `scriptMetadata.json` (`tools/bake_script_metadata.rb`): **184** scripts with their writing-direction and casing facts — rank, age (decoded to the major.minor string), sample_char, id_usage, rtl, lb_letters, has_case, shaping_req, ime, density, origin_country, likely_language — `docs/supplementary-register.md` — rhoella/rhoella#495 |
| `data/territory-info.json` | the CLDR 49 territory information from cldr-core supplemental `territoryInfo.json` (`tools/bake_territory_info.rb`): **258** territories — population, gdp, literacy_percent and the **1,630** language population records (population_percent, official_status, writing_percent?, literacy_percent?); the unknown-region record `ZZ` carries no languages — `docs/supplementary-register.md` — rhoella/rhoella#495 |
| `data/primary-zones.json` | the CLDR 49 primary time zone per territory from cldr-core supplemental `primaryZones.json` (`tools/bake_primary_zones.rb`): **11** territories (CL, CN, DE, EC, ES, MH, MY, NZ, PT, UA, UZ) → primary IANA zone — `docs/supplementary-register.md` — rhoella/rhoella#495 |
| `data/calendar-data.json` | the CLDR 49 calendar metadata from cldr-core supplemental `calendarData.json` (`tools/bake_calendar_data.rb`): **18** calendars — calendar_system (solar/lunar/lunisolar/other), inherit_eras (japanese → gregorian), and the **29** era records (code, start, end, aliases) sorted by CLDR's era index — `docs/supplementary-register.md` — rhoella/rhoella#495 |
| `data/code-mappings.json` | the CLDR 49 code mappings from cldr-core supplemental `codeMappings.json` (`tools/bake_code_mappings.rb`): **492** codes → alpha3, fips10, numeric (strings verbatim, not zero-padded — AD `020`, the currency code ALL `8`); 309 territory codes + 183 currency codes; `EA` and `IC` carry an empty record — `docs/supplementary-register.md` — rhoella/rhoella#495 |
| `data/language-groups.json` | the CLDR 49 language groups from cldr-core supplemental `languageGroups.json` (`tools/bake_language_groups.rb`): **116** groups → sorted member codes (languages and nested subgroups; **6,292** memberships of **6,278** distinct codes) plus `by_language`, the reverse index — `docs/supplementary-register.md` — rhoella/rhoella#495 |
| `data/transforms.json` | all 380 CLDR 49 transforms from the CLDR repository's `common/transforms/*.xml`: id, alias tokens, backward aliases, source/target, direction (45 both), visibility (27 internal), variant, draft status (62) and the `tRule` text verbatim, plus the 629-token alias index (forward alias → transform, backward alias → transform inverted; derived `<target>-<source>` backward tokens for both-direction transforms without one) — rhoella/rhoella#445 |
| `data/layout.json` | the locale text-direction facts from cldr-misc-full `layout.json` (96 baked locales, via the subtag ladder): `character_order` (`left-to-right` / `right-to-left`) and `line_order` (`top-to-bottom`) — rhoella/rhoella#259 |
| `data/context-transforms.json` | the context transforms from cldr-misc-full `contextTransforms.json` (96 baked locales): the `usage` → `context` (`stand_alone` / `ui_list_or_menu`) → transform (`titlecase-firstword` / `no-change`) map; the 48 locales whose ladder declares none take `{}` — rhoella/rhoella#256 |
| `data/character-labels.json` | the character labels from cldr-misc-full `characterLabels.json` (96 baked locales): the `labels` map (86 keys for `en` — `digits` → "digit", `emoji` → "emoji", …) and the `patterns` map (`{0} — all`, `{0}: {1}`, the pluralized `strokes_count_*` templates) — rhoella/rhoella#257 |
| `data/typographic-names.json` | the typographic names from cldr-misc-full `typographic.json` (96 baked locales): `axis_names` (`ital` → italic, `wght` → weight), `style_names` (`ital-subtype-1` → cursive, `opsz-subtype-12` → text) and `feature_names` (`frac` → diagonal fractions, …) — rhoella/rhoella#258 |
| `data/exemplar-characters.json` | the character sets from cldr-misc-full `characters.json` (96 baked locales): the snake_cased characters record — `exemplar_characters` (main), `auxiliary`, `index`, `numbers`, `punctuation`, `ellipsis`, the lenient/stricter scope sets and the rest, as CLDR's bracketed UnicodeSet strings — rhoella/rhoella#255 |
| `data/compact-decimals.json` | the compact decimal patterns from cldr-numbers-full `numbers.json` `decimalFormats-numberSystem-latn` (96 baked locales): per style (`short` / `long`) the magnitude → count → pattern map — `1000` → {"one": "0K", "other": "0K"} short; the count keys stay CLDR's own (plural categories plus the literal "1" exception: fr long 1000 → "mille") — rhoella/rhoella#254 |
| `data/currency-spacing.json` | the currency spacing rules from cldr-numbers-full `numbers.json` `currencyFormats-numberSystem-latn.currencySpacing` (96 baked locales): `before_currency` / `after_currency`, each `currency_match` / `surrounding_match` / `insert_between` — rhoella/rhoella#260 |
| `data/numbering-system-symbols.json` | the per-numbering-system symbol records from cldr-numbers-full `numbers.json` (96 baked locales; 112 system records): every `symbols-numberSystem-<ns>` system each locale carries (latn, plus arab, hanidec, deva, beng, …), each in the number-symbols record shape — the five symbols + the decimal, percent and currency standard patterns — rhoella/rhoella#262 |
| `data/rg-scope.json` | the CLDR regional-grouping scope table from the CLDR repository's `common/supplemental/rgScope.xml` (an XML-only supplemental — not projected into cldr-json): the 16 ordered `rgPath` XPath declarations of the region-grouped value arrays (`currencyData/fractions`, `calendarPreferenceData`, `weekData`, `timeData`, `measurementData`, `unitPreferenceData`) — rhoella/rhoella#261 |
| `data/units/<locale>.json` | per-locale unit vocabulary: long/short/narrow display names, per-plural-category unit patterns, the per/times/power2/power3 compound patterns (rhoella#40), the per-unit grammatical `gender` and the case-qualified `grammatical` patterns (rhoella/rhoella#250) |
| `data/currencies/<locale>.json` | per-locale currency vocabulary: display names, standard + narrow symbols, and the per-plural-category amount patterns composed as `{0} <name>` (cldr-numbers-full) |
| `data/date-formats/<locale>.json` | per-locale gregorian date/time patterns: the twelve standard formats (date/time/datetime × full/long/medium/short) and the `availableFormats` skeleton map (cldr-dates-full), plus the CLDR 49 additions — `day_of_months` (ordinal days, Technical Preview; the 19 locales whose source carries the data), `append_items` (the date↔timezone glue map), `numeric_separators` (Technical Preview) and `placeholder_boundary_spacing` (rhoella/rhoella-cldr#176) |
| `data/date-fields/<locale>.json` | per-locale relative-date vocabulary: field display names, the exact relatives (today/yesterday/tomorrow), and the future/past relative-time patterns (cldr-dates-full) |
| `data/date-intervals/<locale>.json` | per-locale gregorian interval formats: the skeleton-keyed greatest-difference maps, the `intervalFormatFallback` template and the `intervalFormatRanges` selection metadata (cldr-dates-full, rhoella/rhoella#166) |
| `data/time-zones/<locale>.json` | per-locale time zone names vocabulary: the format templates (`hour_format`, `gmt_format`, `gmt_unknown_format`, `dual_offset_format`, `region_format`, `region_format_daylight`, `region_format_standard`, `fallback_format`, plus the CLDR 49 alt-utc forms `gmt_format_alt_utc` and `gmt_unknown_format_alt_utc`), the metazone names (per metazone: long/short × generic/standard/daylight) and the zone table (zone id → `exemplar_city` plus any explicit names) — cldr-dates-full (rhoella/rhoella#184, rhoella/rhoella-cldr#176) |
| `data/time-zone-metazones.json` | the derived current zone → metazone mapping from cldr-core supplemental `metaZones.json` (`metazoneInfo`, the last open-ended `usesMetazone` per zone — 415 zones) |
| `data/manifest.json` | **the seal**: the release pin + sha256 and byte size per artifact |
| `data/delta.json` | the machine-readable delta against the previous release (added/removed/changed artifacts, `tools/bake_delta.rb`) |

Locales (the enumerable baked set — `BAKE_LOCALES` in `tools/bake_cldr.rb`
is THE checked-in constant; extend a group and re-bake to widen): the
union of the three named tiers in the bake — `CORE_LOCALES` (12, the
audited engine surface), `CONSUMER_LOCALES` (26, the consumer set) and
`PLURIMATH_LOCALES` (58, the plurimath number-symbols set) — **96
locales** after dedup. Subtag locales without their own CLDR files serve
their parent's through the inheritance ladder; the artifact records
`inherited_from`.

## The release pin

The CLDR release is ONE constant: `CLDR_RELEASE` in
`tools/bake_cldr.rb` (env `CLDR_RELEASE` overrides) — **49.1.0** as
shipped, recorded in `data/manifest.json`. Syncing is an explicit
decision, never ambient: bump the constant, re-bake (same release +
same tool = byte-identical output; the byte-diff against the previous
artifacts shows exactly which locales/rules changed), commit, ship as a
rhoella-cldr release. A render never generates data.

`ruby tools/bake_all.rb` runs the whole offline bake pipeline in the
canonical order (`bake_cldr.rb`, every family bake, `bake_delta.rb`
twice, `bake_crate_payload.rb`, `verify_cldr.rb`) and fails when the
re-bake leaves `data/` or `rust/payload.tar.zst` dirty — the
reproducibility rehearsal; `.github/workflows/bake-repro.yml` runs it
weekly and on dispatch. The CLDR 50 migration checklist lives in the
rhoella gem's `docs/locale-data-package.md` (§ The bake pipeline).

CLDR 50 readiness (rhoella/rhoella-cldr#178):
[`docs/cldr50-checklist.md`](docs/cldr50-checklist.md) is the
release-day checklist. `ruby tools/cldr_upstream_watch.rb` is the
report-only upstream watch (the release note page, the `release-<N>`
branch/tag, the cldr-json releases, the npm `cldr-core` dist-tags and
the `unicode.org/Public/cldr/` index against the pin) run weekly by
`.github/workflows/cldr-upstream-watch.yml`; `ruby tools/cldr_dry_run.rb
--release REL` bakes a candidate release in a scratch git worktree and
reports the delta without touching the checkout (`--plan` prints the
steps and the fetch URLs). No bake changes until CLDR 50 ships.

## The seal discipline

`data/manifest.json` carries a sha256 and the byte size for every
artifact. Every loader verifies every read against it; a corrupted or
stale artifact raises a named error instead of silently serving wrong
locale data. `ruby tools/verify_cldr.rb` is the offline CI gate: the
seal (every manifest entry matches its file), the inventory (the disk
matches the manifest exactly — no unmanifested files, none missing, and
every baked locale carries its calendar and rbnf artifacts) and the
schema (every artifact validates against its family JSON Schema in
`schemas/`). The committed artifacts are never regenerated in place; a
data upgrade is a deliberate re-bake at a bumped release.

## Data distribution

The full package is 1,318 JSON artifacts (86.8 MB) plus 727 baked
binaries (83.8 MB) — most hosts need a handful of locales. The decision
tree — **full package** (unchanged) vs **subset package** vs **verified
on-demand HTTP fetch** — is in
[`docs/data-distribution.md`](docs/data-distribution.md). Shipped in
0.2.50:

- **Subset builder** — `tools/subset_package.rb` writes a
  locale/family subset of the sealed package (seals copied verbatim,
  manifest rebuilt, deterministic, verified by `tools/verify_cldr.rb`):

  ```
  ruby tools/subset_package.rb --src data --out DIR --locales en,ja[,zh-Hant] [--families a,b]
  ruby tools/subset_package.rb --list-families
  ```

  The output is a complete sealed package the offline loaders read
  unchanged (`RHOELLA_CLDR_DATA=DIR`, or the explicit dir argument).
- **Verified on-demand HTTP loaders** — fetch `manifest.json` once,
  then only the artifacts a call needs; each artifact's sha256 and byte
  size is verified against the manifest **before** it is parsed or
  served, a mismatch raises the wrapper's data error naming the
  artifact, and verified artifacts are cached per loader:
  - TypeScript/JavaScript: `rhoella-cldr/fetch` (`remote(baseUrl)`;
    browser-clean — global `fetch` + WebCrypto SHA-256) — also
    re-exported from the main entry;
  - Python: `rhoella_cldr.remote(base_url)` / `RemotePackage`;
  - Ruby: `Rhoella::Cldr::Remote.new(base_url)` (`require "rhoella/cldr/loader"`);
  - Rust: the crate embeds its data and carries no network stack —
    `parse_manifest` + `verify_artifact` are the in-memory seam for a
    host's own HTTP client.

  ```
  ruby -Ilib -e 'require "rhoella/cldr/loader"; r = Rhoella::Cldr::Remote.new("https://cdn.example/rhoella-cldr/0.2.50"); p r.calendar("en")["locale"]'
  ```

**Deferred to the owner decision:** per-locale/per-region *registry*
package splits (npm scoped packages, PyPI extras, gem variants, crate
features) are not published — the subset builder and the on-demand
loaders cover the need without multiplying registry entries.

## JSON Schemas

`schemas/` holds one [JSON Schema](https://json-schema.org/) (draft
2020-12) per artifact family — the machine-readable contract alongside
the sha256 seal. `schemas/manifest.schema.json` and
`schemas/delta.schema.json` describe the top-level seal and delta;
`schemas/family-manifest.schema.json` every `<family>/manifest.json`;
`schemas/collation-root.schema.json` the UCA root table; and
`schemas/<family>.schema.json` validates both `<family>/<locale>.json`
and `<family>.json` (the families share `schemas/cldr-common.schema.json`
for the release string, locale codes, string maps and manifest entries).

`ruby tools/schema_check.rb` validates all 1,324 sealed artifacts against
their schemas with a stdlib-only draft-2020-12 subset validator;
`ruby tools/verify_cldr.rb` embeds the same check as its third gate. A
schema violation fails the seal gate like a checksum mismatch. The
schemas state the JSON shape; the lookup laws live in the rhoella gem's
`docs/locale-data-package.md`. The gem, npm and PyPI wrappers ship
`schemas/` alongside `data/`.

The twitter_cldr equivalence oracle (the retirement gate that made
"replaces twitter_cldr" TRUE rather than asserted) runs in the rhoella
monorepo, where the engine lives — `tools/verify_cldr.rb --twitter`
there. The package stays pure data.

## How each runtime consumes the package

| runtime | package | consumes via | status |
|---|---|---|---|
| Ruby | [`rhoella-cldr` gem](https://rubygems.org/gems/rhoella-cldr) (this repo) | the gem's `data/` files — `Rhoella::Cldr` lazily requires `rhoella/cldr/data` and reads `Rhoella::Cldr::Data::PATH`, checksum-verifying every read | shipped |
| TypeScript | `rhoella-cldr` npm wrapper | follow-up once its Trusted Publisher is registered on npm | planned |
| Rust | `rhoella-cldr` crate | follow-up once its Trusted Publisher is registered on crates.io | planned |
| Python | `rhoella-cldr` PyPI distribution | follow-up once its Trusted Publisher is registered on PyPI | planned |

## The consumers

| consumer | needs | install |
|---|---|---|
| Fluent-only hosts (message catalogs, no locale surfaces) | rhoella alone | `rhoella` |
| metanorma/isodoc stacks (xref spellout, calendar names, plurals), kaleidl label catalogs | both | `rhoella` + `rhoella-cldr` |
| rhoella-ts / rhoella-rs / rhoella-py parity suites | both, at the shared testsuite pin | wrapper + data wrapper (planned) |

## The rhoella loader resolution order

`Rhoella::Cldr` finds this package in a fixed order:

1. the explicit path a host or test passes (`Rhoella::Cldr.data_path =`),
2. the installed `rhoella-cldr` gem (`require "rhoella/cldr/data"` —
   silently skipped when the gem is absent),
3. `ENV["RHOELLA_CLDR_DATA"]`,
4. otherwise the locale functions raise `CldrError` with the install
   hint above.

Core Fluent resolution is untouched by all of this — patterns resolve,
functions like NUMBER render, and selects match on exact string keys
without the package; only the locale surfaces (including the numeric
plural SELECT arm) read it.

## Development

```
ruby tools/verify_cldr.rb        # the CI gate: seal + inventory + schema (a DIR argument verifies a subset package)
ruby tools/verify_cldr.rb DIR    # the same gate on a sealed package directory (e.g. a subset)
ruby tools/schema_check.rb       # the schema gate alone (all 1,324 artifacts)
ruby tools/bake_cldr.rb          # re-bake at the pinned release (deliberate, offline)
ruby test/test_subset_package.rb # the subset builder tests
ruby -Ilib test/test_loader.rb   # the Ruby verified HTTP loader tests
```

## Trust signals

- **Build provenance**: the npm tarball, the PyPI wheel and the crates.io
  `.crate` are attested with SLSA build provenance through
  `actions/attest-build-provenance` in the release workflows — verify a
  downloaded file with
  `gh attestation verify <file> --repo rhoella/rhoella-cldr`.
- **Trusted publishing**: npm, PyPI and crates.io uploads use OIDC
  trusted publishing with no long-lived tokens; the gem publishes
  through the metanorma/ci reusable workflow.
- **Sealed data**: every artifact is SHA-256 sealed in `manifest.json`
  and verified by `tools/verify_cldr.rb` (seal, inventory, schemas) —
  see `SECURITY.md` for the scope of the seal guarantee.
- **Scorecard**: the repository is scored by the OpenSSF Scorecard
  (badge above, `.github/workflows/scorecard.yml`).

## License

BSD-2-Clause. Part of the rhoella fleet — see
[rhoella/rhoella](https://github.com/rhoella/rhoella).
