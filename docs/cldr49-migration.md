# CLDR 49 migration — what the package bakes, what is deferred

The package pins CLDR **49.1.0** (cldr-json `49.1.0`, UCD 18.0.0).
This page is the CLDR 49 feature checklist (rhoella/rhoella-cldr#176,
rhoella/rhoella-cldr#180): every new CLDR 49 data feature the package
carries, the artifact and field it lives in, whether CLDR marks it
Technical Preview, and the items that are explicitly not carried.

Sources: [Unicode CLDR 49 Released](https://blog.unicode.org/2026/10/unicode-cldr-49-released.html)
(2026-10-22) and the [CLDR 49 release note](https://cldr.unicode.org/downloads/cldr-49)

The next release's readiness checklist — the weekly upstream watch and
the dry-run bake tool — is [`docs/cldr50-checklist.md`](cldr50-checklist.md)
(rhoella/rhoella-cldr#178).
(the Technical Preview marks below are the release note's `<em>Technical Preview</em>` labels).

## Feature checklist

| CLDR 49 feature | Status | In the package | Source |
|---|---|---|---|
| Client coverage data (pathCoverage, **Technical Preview**) | **baked** | `data/client-coverage.json` — 551 locales, 4,968 rules, 10,159 level tests, 2,270 `%variables` | `cldr-core/pathCoverage/*.txt` |
| Append Items — date & timezone glue (`Date-Timezone`, `Time-Day-Of-Week`, …) | **baked** | `date-formats/<locale>.json` → `append_items` (13 keys × 96 locales) | `cldr-dates-full/main/<loc>/ca-gregorian.json` `dateTimeFormats.appendItems` |
| Ordinal days (`dayOfMonth`, **Technical Preview**) | **baked** | `date-formats/<locale>.json` → `day_of_months` (the 19 locales carrying the data: `en`, `en-001`, `en-150`, `en-AU`, `en-CA`, `en-GB`, `en-IE`, `en-IN`, `en-NZ`, `en-SG`, `en-US`, `en-ZA`, `fr`, `fr-BE`, `fr-CA`, `fr-CH`, `ka`, `mk`, `uk`; 49.1 carries the `format`/`abbreviated` width only) | `ca-gregorian.json` `dayOfMonths` |
| Numeric datetime separators (`numericDateSeparator`, `numericTimeSeparator`; **Technical Preview**) | **baked** | `date-formats/<locale>.json` → `numeric_separators` (`numeric_date_separator`, `numeric_time_separator` × 96 locales) | `ca-gregorian.json` `dateTimeFormats.numericSeparators` |
| placeholderBoundarySpacing (digit-digit, scopes datetime — the digit-merge guard, e.g. GMT-8 17 instead of GMT-817) | **baked** | `date-formats/<locale>.json` → `placeholder_boundary_spacing` (records `{scopes, type, spacing}`; the one CLDR 49 record: `datetime` / `digit-digit` / `" "` × 96 locales) | `cldr-misc-full/main/<loc>/characters.json` (`datetime-type-digit-digit`) |
| alt (alternative) forms of `gmtFormat` / `gmtUnknownFormat` (the localized “UTC” equivalents) | **baked** | `time-zones/<locale>.json` → `formats.gmt_format_alt_utc`, `formats.gmt_unknown_format_alt_utc` (× 96 locales; `en`: `UTC{0}` / `UTC+?`, `ar`: the localized UTC wording) | `cldr-dates-full/main/<loc>/timeZoneNames.json` |
| Nested bracket replacement (`nestedBracketReplacement`, introduced 48.2 and documented with CLDR 49) | **baked** | `display-names/<locale>.json` → `nested_bracket_replacement` (`{ "(" : "[", "（" : "［", ")" : "]", "）" : "］" }` × 96 locales) | `cldr-misc-full/main/<loc>/characters.json` |
| Dual format for zones with two offsets (`dualOffsetFormat`) | already baked (pre-49) | `time-zones/<locale>.json` → `formats.dual_offset_format` | unchanged by 49.1 |
| `intervalFormatRange` / additional skeleton-patterns | already carried (pre-49) | `date-intervals/<locale>.json`, `date-formats/<locale>.json` `skeletons` | the 49.1 re-bake is in place |
| Deprecated Japanese era data before Meiji | **verified gone** | `calendars/ja.json` → `japanese.eras` keys are exactly `232`–`236` (明治 / 大正 / 昭和 / 平成 / 令和) | pinned by `test/test_cldr49.rb` |
| New units (conversions and formatting) | **audited baked** | `units/<locale>.json` `forms.{long,short,narrow}` carry `force-poundal` (poundal), `force-dyne` (dynes), `length-milliinch` (US mil — long “mils”, short/narrow “mil”) in all 96 locales | `cldr-units-full/main/<loc>/units.json` |
| Number spellout: added / improved RBNF rules (Catalan, Italian, Croatian, Greek, Romanian, Ukrainian, …) | **audited baked** | `rbnf/<locale>.json` re-baked from `cldr-rbnf` 49.1.0 — rule counts pinned in `test/test_cldr49.rb` (ca 21+5, it 33+3, hr 44, el 21+1, ro 9+1, uk 54+4) | `cldr-rbnf` 49.1.0 |
| Plural / ordinal rule additions (`es`/`af`/`bg` ordinals; `gl`/`vi` cardinals) | **audited baked** | `plural-rules.json` (`ordinal.es`, `ordinal.af`, `ordinal.bg`, `cardinal.gl`, `cardinal.vi` rules pinned in `test/test_cldr49.rb`) | `cldr-core/supplemental/{plurals,ordinals}.json` |
| Localized locale option names (`typeValue`) | **deferred (out of scope)** | the 49.1 cldr-json export ships only a minimal `typeValues.json` (`no`/`yes`; 428 locales) and the locale option names the feature serves are already baked in `display-names` `types` — nothing added | `cldr-localenames-full/main/<loc>/typeValues.json` |
| `numberSystem` in currency formats | **not in 49.1 cldr-json** | scanned every `cldr-numbers-full` locale: no currency entry carries `numberSystem` in the 49.1 export — no bake change | `cldr-numbers-full` |

## Technical Preview features — how they ship

Per the CLDR 49 release note, **`dayOfMonth`** and
**`numericDateSeparator`/`numericTimeSeparator`** are Technical Preview
features, and the **client coverage data (`pathCoverage`)** files
declare themselves Tech Preview (“The format of these files is
provisional”, `cldr-core/pathCoverage/README.md`). They ship behind
explicitly named additive fields so a consumer opts in:

* `date-formats/<locale>.json` → `day_of_months` (only present for the
  locales whose source carries the data — absent elsewhere, never a
  null placeholder), `numeric_separators`;
* `client-coverage.json` → `"tech_preview": true` at the top, plus the
  `levels` vocabulary.

The other CLDR 49 additions (`append_items`, `placeholder_boundary_spacing`,
`nested_bracket_replacement`, the alt-utc GMT forms) are not labelled
Technical Preview and are required for the families that carry them
where the source provides them.

## `client-coverage.json` — shape and evaluation

`tools/bake_client_coverage.rb` preserves the Tech Preview text format
structurally: per locale file (the pathCoverage file stem — CLDR's
underscore locale ids, e.g. `en_001`, `en_GB`, `zh_Hant` — plus `root`):

| key | meaning |
|---|---|
| `import` | the imported locale (`"root"` for every file but `root`, which is `null`); a file's own rules and variables override the imported ones |
| `variables` | the `%name = value,value,…` assignments as string arrays; matcher values reference them as `"%name"` |
| `rules` | one entry per `path=<chassis>` rule: `path` (the LDML XPath chassis), `tests` (in file order: `{"when": [{attr, not, values}, …], "level": …}` — the `attrN` matchers since the previous level line are ANDed; `not` is the `!` negation; a rule may have zero tests), `else` (the rule's `elseLevel`) |

The five coverage levels are `core` < `basic` < `moderate` < `modern` <
`comprehensive`. To resolve a path: convert it to its chassis plus
attribute values, merge the import chain (own rules/variables override
the imported ones), look the chassis up, evaluate its tests in order
(each matcher passes when every attribute value is in, or for `not`, not
in, the matcher's value set — `%variables` resolved), and return the
first matching test's level or the rule's `else` (a chassis with no rule
is `comprehensive`).

## Tests and gates

* `schemas/client-coverage.schema.json` (new) and the extended
  `schemas/date-formats.schema.json`, `schemas/display-names.schema.json`,
  `schemas/time-zones.schema.json`.
* `tools/verify_cldr.rb` — `check_client_coverage` (level vocabulary,
  import targets, variable chains, matcher and level shapes, the
  `%variable` references resolving along the import chain).
* `test/test_cldr49.rb` — the data assertions for every row above and
  the subset-builder inclusion (`--families client-coverage`).
* `tools/bake_all.rb` picks the new bake up automatically
  (`tools/bake_client_coverage.rb`), so the weekly bake-repro gate
  reproduces `client-coverage.json` byte for byte.
