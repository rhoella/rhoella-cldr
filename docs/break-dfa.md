# The break-DFA tables (UAX #14/#29 state machines, L2/26-135)

`data/break-dfa.json` carries the Unicode deterministic-finite-automaton
tables for line breaking and the three UAX #29 segmentation algorithms —
grapheme clusters, words and sentences — from **L2/26-135, *Finite
automata for line breaking and segmentation*** (Robert Bastian, Robin
Leroy, 2026-07-27,
<https://www.unicode.org/L2/L2026/26135-finite-automata.pdf>) and the
**PRI #555** review data files for **Unicode 18.0.0**
(<https://unicode.org/review/pri555/18.0.0/>).

## Provenance and publication status

PRI #555 closed on 2026-10-05 with the resolution *"Feedback received
has been incorporated into the text, and the UTS will be published."*
The proposal adds §9.3 *Implementation using a Deterministic Finite
Automaton* to UAX #14 and amends §6.3 of UAX #29 to reference the state
machine files; it states that files for later versions of the Standard
"would likely be published at
`https://unicode.org/Public/<version>/ucd/auxiliary/`". As of the
Unicode 18.0.0 release the tables are **not yet in the UCD tree** (UAX
#14 revision 57 and UAX #29 revision 49 do not carry the new section
yet; `Public/18.0.0/ucd/auxiliary/` has no `*Symbols.txt` /
`*States.txt` / `*Transitions.txt`), so the bake pins the exact PRI #555
18.0.0 files from the review directory:

- every source file's sha256 is pinned in the bake tool
  (`tools/bake_break_dfa.rb`, `SOURCES`) and recorded in the artifact's
  `source.files` map with its byte size and its own `# Date:` header
  (2026-09-30);
- the artifact records the document URL, the PRI URL, the base URL and
  the publication status string.

When Unicode publishes the tables in the UCD tree (expected under
`Public/18.0.0/ucd/auxiliary/` or with the next UAX revision), re-bake
against those files: a sha256 mismatch raises, so diff the canonical
files against the pinned review bytes before updating `SOURCES`.

The files were read from the offline cache
(`<CLDR_CACHE>/break-dfa-18.0.0/`, override with `BREAK_DFA_CACHE`); CI
never downloads — the `bake-repro` workflow fetches them into the cache
like the other pinned sources.

## Artifact shape

```
cldr_release        "49.1.0"      (the package's CLDR release)
unicode_version     "18.0.0"
properties_artifact "unicode-properties.json"
source              {document, document_url, pri, base_url, status,
                     files: { <file name>: {sha256, bytes, date} }}
kinds               { grapheme | word | sentence | line: {
                        symbols:     [ {name, set, fallback, strings} ],
                        states:      [ {name, accepting, lookahead, break_type} ],
                        transitions: [ [from_state, symbol, to_state] ],
                        eot_symbol:  "<symbol name>" } }
tailorings          { line:     { cj, loose, loose_cj, normal, normal_cj: [ {from, to} ] },
                      sentence: { el: [ {from, to} ] } }
```

Each kind carries the three L2/26-135 files:

| file | record |
|---|---|
| `<Kind>Symbols.txt` | symbol name → `set` (the UnicodeSet definition **verbatim**), optional non-dictionary `fallback` symbol (the third field — dictionary symbols of the complex-context scripts, e.g. `SAmMnmMc` → `AImEastAsian\|ALmEastAsianmDottedCircle\|SG\|XXmExtPictUnassigned`, `SA_Mn\|SA_Mc` → `CM`), and the `strings` — the `[{...}]` string elements extracted from the definition |
| `<Kind>States.txt` | state name → `accepting` (`Yes`, `No`, or a lookahead name), `lookahead` (name or null) and `break_type` (word: `Letter` / `Number`; sentence: `Nonterminated`; line: `Mandatory`; grapheme: none) |
| `<Kind>Transitions.txt` | `[from state, symbol, to state]` rows |

Counts at 18.0.0: grapheme 20 symbols / 14 states / 99 transitions (no
lookaheads, no break types); word 24 / 27 / 223 (types `Letter`,
`Number`; 4 dictionary symbols); sentence 14 / 13 / 103 (type
`Nonterminated`); line 72 / 144 / 7,592 (type `Mandatory`, one lookahead
`ZW / CM`, 2 dictionary symbols, 8 shadow symbols).

`eot_symbol` names the symbol whose definition carries the end-of-text
string `"eot"` (grapheme `eot`; word `eot`; sentence `Sep|eot`; line
`BK|NL|eot`). The line shadow symbols (`EAST_ASIAN_UNCLASSIFIED`,
`NON_EAST_ASIAN_LOOSE_IN`, `EAST_ASIAN_LOOSE_IN`,
`NON_EAST_ASIAN_UNCLASSIFIED`, `NON_EAST_ASIAN_POX`, `EAST_ASIAN_POX`,
`NON_EAST_ASIAN_PRX`, `EAST_ASIAN_PRX`) have string-only definitions
(`[[{NAME}]]`) and are never encountered in the untailored DFA: the CSS
tailorings remap characters onto them.

The tailorings are character mappings (`from` UnicodeSet expression ;
`to` single-element UnicodeSet — a code point or a shadow-symbol
string):

| kind / key | file | mappings |
|---|---|---:|
| line `normal`, `loose`, `loose_cj` | `LineBreakTailoring_{normal,loose,loose_cj}.txt` | 1, 4, 16 |
| line `normal_cj` | `LineBreakTailoring_normal_cj.txt` | 4 |
| line `cj` | `LineBreakTailoring_cj.txt` | 2 |
| sentence `el` | `SentenceBreakTailoring_el.txt` | 1 |

## Using the tables

The break algorithm is the L2/26-135 §9.3.2 pseudocode (`Get_Breaks`):
the DFA recognizes the **break-to-break language** — from a break
position, start at state `START` and read symbols; when a state's
`Accepting` is `Yes`, remember the position and its `break_type`; when
it is a lookahead name and that lookahead was recorded, break at the
recorded position with the state's break type; a state carrying a
`lookahead` records the current position under that name; a missing
transition falls back to the last accepting position. At the end of the
text the symbol is the `eot_symbol`'s symbol (the symbol containing the
string `"eot"`). For word break the break type of the segment that just
ended is `Letter` (word-like) or `Number` (number-like) or empty
(interword); for sentence it is `Nonterminated` when no sentence
terminator was found before the paragraph end; for line `Mandatory`
marks a mandatory break.

Engine notes for the Rust core implementation (`rhoella-rs`):

- **Symbol resolution**: a symbol's `set` is a UnicodeSet expression. The
  constructs used are `\p{...}` / `\P{...}` property escapes, the
  ICU-style `[:Prop = Value:]` (e.g. `[:Hiragana:]`,
  `[:lb=HH:]`, `[:LineBreak = Complex_Context:]`), set algebra
  (`-` difference, `&` intersection, `[[..][..]]` unions), literal
  characters, `\uXXXX` escapes, and the string elements `[{eot}]` /
  `[{NAME}]`. Property names are matched under **UAX #44 loose
  matching** (`LineBreak` → `Line_Break`); values resolve through
  `value_aliases` (`Quotation` → `QU`, `Complex_Context` → `SA`,
  `True` → the binary `True` table). `\N{...}` character names appear
  only in `SentenceBreakTailoring_el.txt` (`\N{SEMICOLON}` = U+003B,
  `\N{GREEK QUESTION MARK}` = U+037E per UnicodeData 18.0.0) — resolve
  those two names directly or ship a name table; the name → code point
  table is not part of the sealed package.
- **Strings**: a symbol with `strings` is a string-bearing symbol — the
  `eot` marker symbol (matched only at end of text) and the line shadow
  symbols (unreachable untailored; reachable only via a tailoring's
  `to` target).
- **Tailorings**: apply a tailoring by remapping the code points matched
  by each `from` expression to the symbol containing the `to` element
  (for a shadow-symbol target the symbol with that string; for a code
  point the symbol whose set contains it). The CSS `cj`/`normal`/
  `loose` sets compose as the proposal's §9.3.3.3 table.
- **Gating**: the DFA must give the same boundaries as the rule engine
  on the 281-case segmentation oracle and the UCD break tests; the
  engine keeps both paths (the rule interpreter remains the reference
  and the DFA the fast path).

The sibling `unicode-properties.json` holds the property tables;
`segmentation-rules.json` holds the CLDR rule chains the interpreter
uses (see `docs/unicode18-rules.md` for the Unicode 18 GB9c override).
