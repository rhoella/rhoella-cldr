# Unicode 18.0.0 segmentation rule revisions in the sealed artifacts

The package pins CLDR **49.1.0** (UCD **18.0.0**). CLDR 49.1's
`common/segments/root.xml` predates the Unicode 18.0.0 revisions to UAX
#29 and UAX #14, so `data/segmentation-rules.json` carries the Unicode 18
final rule where the texts differ, and records every replacement in its
`overrides` array (rhoella/rhoella-cldr#177).

Sources (retrieved 2026-12-31):

- UAX #29, revision 48 (Unicode 18.0.0) — <https://www.unicode.org/reports/tr29/tr29-48.html>
  — “Rule GB9c: Change Rule GB9c in UAX #29 to
  `\p{InCB=Linker} \p{InCB=Extend}* × \p{InCB=Consonant}`. [187-C47]”
- UAX #14, revision 57 (Unicode 18.0.0) — <https://www.unicode.org/reports/tr14/tr14-57.html>
  — “Changed the Line_Break assignment of U+2012 FIGURE DASH and U+2013 EN
  DASH from HH to BA, and the Line_Break assignment of U+00AD SOFT HYPHEN
  from BA to HH. [187-C45] Changed rule LB12a to disallow a break between
  BA and GL, e.g., between EN DASH and NO-BREAK SPACE. [187-C46]”

## What changed in the package

| Revision | Where | Baked state |
|---|---|---|
| GB9c [187-C47] | `data/segmentation-rules.json` → `rulesets.grapheme` rule `9.3` | **overridden**: the rule text is `\p{Indic_Conjunct_Break=Linker} \p{Indic_Conjunct_Break=Extend}* × \p{Indic_Conjunct_Break=Consonant}`; the `overrides` block records the Unicode source and the original CLDR 49.1 text (`$LinkingConsonant $ConjunctExtender* $ConjunctLinker $ConjunctExtender* × $LinkingConsonant`). The CLDR variable definitions stay verbatim. |
| LB12a [187-C46] | `data/segmentation-rules.json` → `rulesets.line` rule `12.1` | **already final**: CLDR 49.1 rule 12.1 is `[^ $SP $BA $HY $HH] × $GL` (no break between BA and GL) — no override. |
| Line_Break reassignments [187-C45] | `data/unicode-properties.json` → `Line_Break` | **already final** (from UCD 18.0.0 `extracted/DerivedLineBreak.txt`): U+2012 FIGURE DASH and U+2013 EN DASH are `BA`, U+00AD SOFT HYPHEN is `HH` (U+00B7 MIDDLE DOT and U+0387 GREEK ANO TELEIA are `IS`, unchanged). |
| Indic_Conjunct_Break | `data/unicode-properties.json` → `Indic_Conjunct_Break` | **already final**: the UCD 18.0.0 derived values from `DerivedCoreProperties.txt` (`InCB` rows): e.g. U+0915 KA = `Consonant`, U+094D VIRAMA = `Linker`, U+093C NUKTA = `Extend`, U+0041 A = `None`. |

The bake tool reads the CLDR source every run: an override whose target
rule already carries the Unicode text (a future CLDR release adopting the
revision) is dropped, and a rule whose text is neither the recorded CLDR
form nor the Unicode text raises — the bake never silently rewrites an
unknown rule.

## Effect on the UCD 18.0.0 break tests

The reference's `tools/line_break_gate.rb` compares the engine against the
UCD 18.0.0 default break tests:

- **Grapheme**: with GB9c at the Unicode 18 text the 10
  `grapheme-gb9c-revision` differences are gone (853/853 pass, 0 ruled).
- **Line**: the 9 `line-break-lb12a-ba-gl` differences remain a documented
  test-data note — the UCD 18.0 `LineBreakTest.txt` was generated from a
  rule without `BA` in LB12a, while the final UAX #14 Table 4 mapping and
  CLDR 49.1 (and therefore the baked rule 12.1) exclude `BA`
  (`[^SP BA HY HH] × GL`). The engine follows the final rule.

## Validation

`test/test_unicode_data.rb` pins the GB9c rule text, the override record,
the LB12a rule text, the Line_Break values and the InCB values;
`tools/verify_cldr.rb` validates the `overrides` structure
(`schemas/segmentation-rules.schema.json` `$defs.rule_override`).
