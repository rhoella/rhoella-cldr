# The CLDR supplementary register

Six CLDR 49.1 supplemental artifacts sealed from the pinned
`unicode-org/cldr-json` release (`cldr-core/scriptMetadata.json` and
`cldr-core/supplemental/*.json`; rhoella/rhoella#495,
rhoella/rhoella-cldr#191). Each has its own baker under `tools/`, its
schema under `schemas/`, and its seal entry in `data/manifest.json`.

## Provenance and shapes

The CLDR-side `cldr_release` is in every artifact; the bakers read the
extracted cldr-json release tree (`<CLDR_CACHE>/cldr-json-49.1.0/`).
CLDR's `_`-prefixed JSON attribute keys are normalised to the snake_case
record fields listed here; the CLDR enum/verb tokens are kept verbatim.

### `data/script-metadata.json` — `tools/bake_script_metadata.rb`

`cldr-core/scriptMetadata.json`: **184** scripts, keyed by the 4-letter
script code (sorted), each record:

| field | source | meaning |
|---|---|---|
| `rank` | `rank` | the CLDR script rank |
| `age` | `age` (`m_version_` packed as major·2^24 + minor·2^16) | decoded to the `major.minor` string (`"1.1"`) |
| `sample_char` | `sampleChar` | the sample character |
| `id_usage` | `idUsage` | `RECOMMENDED` / `LIMITED_USE` / `EXCLUSION` / `UNKNOWN` |
| `rtl` | `rtl` | `YES` / `NO` / `UNKNOWN` |
| `lb_letters` | `lbLetters` | `YES` / `NO` / `UNKNOWN` |
| `has_case` | `hasCase` | `YES` / `NO` / `UNKNOWN` |
| `shaping_req` | `shapingReq` | `NO` / `MIN` / `YES` / `UNKNOWN` |
| `ime` | `ime` | `YES` / `NO` / `UNKNOWN` |
| `density` | `density` | the CLDR density rank (1–3; -1 unknown) |
| `origin_country` | `originCountry` | the origin territory code |
| `likely_language` | `likelyLanguage` | the likely language code |

### `data/territory-info.json` — `tools/bake_territory_info.rb`

`cldr-core/supplemental/territoryInfo.json`: **258** territories
(sorted), each record `{ population, gdp, literacy_percent, languages }`:
`population` and `gdp` are integers (CLDR's strings parsed);
`literacy_percent` a number; `languages` maps the language code (sorted)
to `{ population_percent, official_status?, writing_percent?,
literacy_percent? }` — **1,630** language records in all. The
`official_status` is `official`, `official_regional` or
`de_facto_official`. The unknown-region record `ZZ` carries no
languages (`{}`).

### `data/primary-zones.json` — `tools/bake_primary_zones.rb`

`cldr-core/supplemental/primaryZones.json`: **11** territories (CL, CN,
DE, EC, ES, MH, MY, NZ, PT, UA, UZ) mapped to their primary IANA time
zone, sorted by territory.

### `data/calendar-data.json` — `tools/bake_calendar_data.rb`

`cldr-core/supplemental/calendarData.json`: **18** calendars (sorted),
each record `{ calendar_system?, inherit_eras?, eras }`:
`calendar_system` is `solar` / `lunar` / `lunisolar` / `other`;
`inherit_eras` is `{ "calendar": … }` (japanese inherits gregorian);
`eras` is an array sorted by CLDR's era index — **29** era records in
all — each `{ code?, start?, end?, aliases? }` (`aliases` split into a
list). `generic` carries an empty `eras` array and no system.

### `data/code-mappings.json` — `tools/bake_code_mappings.rb`

`cldr-core/supplemental/codeMappings.json`: **492** codes (sorted), each
`{ alpha3?, fips10?, numeric? }` with the strings verbatim — the numeric
strings are **not zero-padded** in CLDR (`AD` → `020`, the currency code
`ALL` → `8`). The 2-letter keys are territories (**309**: alpha3 307,
numeric 303, fips10 149); the 3-letter keys are currency codes (**183**,
numeric only). Two codes (`EA`, `IC`) carry an empty record.

### `data/language-groups.json` — `tools/bake_language_groups.rb`

`cldr-core/supplemental/languageGroups.json`: **116** groups (sorted),
each mapped to its sorted member codes — languages and nested subgroup
ids (`gem` → `gme gmq gmw`; `aav` → 23 codes) — **6,292** memberships of
**6,278** distinct codes — plus `by_language`, the reverse index (member
code → sorted groups; `en` → `gmw`).

## Counts and pins

`test/test_supplementary_register.rb` pins the seals, the counts above,
spot values (Latn/Arab script facts, DE/US/ZZ territory records, DE/CL
primary zones and the absence of JP/US, the gregorian and japanese
calendar eras, AD/AA/USD/ALL/EA/IC code mappings, the `gem`/`en`/`aav`
language groups), the sortedness of every map, the exact inverse
relation between `groups` and `by_language`, and the subset builder
carrying the register families. `tools/verify_cldr.rb` checks the
`cldr_release` and record counts plus the seals and the schemas.
