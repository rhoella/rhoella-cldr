# frozen_string_literal: true

# The Unicode data bake tests (rhoella/rhoella#442, #445, rhoella-cldr#179):
# the artifacts the segmentation and transform/unit-conversion engines read
# — unicode-properties.json (UCD 18.0.0 property tables),
# segmentation-rules.json (CLDR segmentation rule chains), transforms.json
# (the CLDR transform rules + alias index), unit-conversion.json (the CLDR
# conversion tables) and break-dfa.json (the L2/26-135 PRI #555 Unicode
# 18.0.0 break DFAs) — are sealed, complete, and consistent with each
# other: every Unicode property reference in every baked CLDR rule and
# DFA symbol resolves against the property artifact under the documented
# lookup rules, the segmentation, transform and DFA shapes hold, and the
# unit-conversion tables reproduce known conversions (exact rational
# arithmetic).
#
#   ruby test/test_unicode_data.rb

require_relative "test_helper"
require "json"

REPO = TestHelper::REPO_ROOT
DATA = File.join(REPO, "data")
MANIFEST = JSON.parse(File.read(File.join(DATA, "manifest.json")))

def artifact(name)
  JSON.parse(File.read(File.join(DATA, name)))
end

PROPS = artifact("unicode-properties.json")
SEG_RULES = artifact("segmentation-rules.json")
TRANSFORMS = artifact("transforms.json")
UNITS = artifact("unit-conversion.json")
BREAK_DFA = artifact("break-dfa.json")

# --- the documented property lookup -------------------------------------------------

def value_of(prop, cp)
  table = PROPS["properties"][prop]
  raise "no property #{prop}" unless table

  # binary shortcut
  return "True" if table.key?("True") && !table.key?("False") && table["True"].any? { |lo, hi| cp.between?(lo, hi) }

  groups = %w[C L LC M N P S Z]
  table.each do |value, ranges|
    next if prop == "General_Category" && groups.include?(value)

    return value if ranges.any? { |lo, hi| cp.between?(lo, hi) }
  end
  raise "no value for #{prop} at U+#{cp.to_s(16)}"
end

# \p{Prop=Value} / \\p{Prop}: returns the canonical property and value.
def resolve_property_expression(inner)
  props = PROPS["properties"]
  pa = PROPS["property_aliases"]
  va = PROPS["value_aliases"]
  if inner.include?("=")
    p_tok, v_tok = inner.split("=", 2)
    prop = pa[p_tok]
    raise "unknown property #{p_tok.inspect}" unless prop

    canon = (va[prop] || {})[v_tok] || v_tok
    raise "unknown value #{prop}=#{v_tok.inspect}" unless props[prop].key?(canon)

    [prop, canon]
  else
    # bare name: binary property, then General_Category value, then Script value
    if pa[inner] && props[pa[inner]].key?("True")
      [pa[inner], "True"]
    elsif (va["General_Category"] || {})[inner] &&
          props["General_Category"].key?(va["General_Category"][inner])
      ["General_Category", va["General_Category"][inner]]
    elsif (va["Script"] || {})[inner] && props["Script"].key?(va["Script"][inner])
      ["Script", va["Script"][inner]]
    else
      raise "unresolved bare property #{inner.inspect}"
    end
  end
end

# --- tests ----------------------------------------------------------------------------

check("the four artifacts are sealed in the manifest") do
  %w[unicode-properties.json segmentation-rules.json transforms.json unit-conversion.json break-dfa.json].each do |name|
    assert MANIFEST["artifacts"].key?(name), "#{name} is not sealed"
    assert_equal MANIFEST["cldr_release"], artifact(name)["cldr_release"], "#{name} release"
  end
  assert_equal PROPS["cldr_release"], MANIFEST["cldr_release"]
  assert_equal "18.0.0", PROPS["unicode_version"]
  assert_equal PROPS["unicode_version"], SEG_RULES["unicode_version"]
  assert_equal PROPS["unicode_version"], TRANSFORMS["unicode_version"]
  assert_equal PROPS["unicode_version"], BREAK_DFA["unicode_version"]
  assert_equal "unicode-properties.json", BREAK_DFA["properties_artifact"]
end

check("unicode-properties tables cover U+0000..U+10FFFF exactly once") do
  max = 0x10FFFF
  groups = %w[C L LC M N P S Z]
  PROPS["properties"].each do |name, table|
    covered = []
    table.each do |value, ranges|
      prev = -1
      ranges.each do |lo, hi|
        assert lo.is_a?(Integer) && hi.is_a?(Integer), "#{name}.#{value} non-integer range"
        assert lo >= 0 && lo <= hi && hi <= max, "#{name}.#{value} range out of bounds"
        assert lo > prev, "#{name}.#{value} unsorted/overlap"
        prev = hi
      end
      covered.concat(ranges) unless name == "General_Category" && groups.include?(value)
    end
    cur = 0
    covered.sort_by(&:first).each do |lo, hi|
      assert_equal cur, lo, "#{name} gap at U+#{cur.to_s(16)}"
      cur = hi + 1
    end
    assert_equal max + 1, cur, "#{name} coverage end"
  end
end

check("unicode-properties lookups") do
  assert_equal "Lu", value_of("General_Category", "A".ord)
  assert_equal "Ll", value_of("General_Category", "a".ord)
  assert_equal "Mn", value_of("General_Category", 0x0301)
  assert_equal "Cn", value_of("General_Category", 0x0378)
  assert_equal "Latin", value_of("Script", "A".ord)
  assert_equal "Greek", value_of("Script", 0x03B1)
  assert_equal "Hiragana", value_of("Script", 0x3042)
  assert_equal "Han", value_of("Script", 0x4E00)
  assert_equal "Basic Latin", value_of("Block", "A".ord)
  assert_equal "Arabic", value_of("Block", 0x0627)
  assert_equal "No_Block", value_of("Block", 0x2FE0)
  assert_equal "230", value_of("Canonical_Combining_Class", 0x0301)
  assert_equal "0", value_of("Canonical_Combining_Class", "A".ord)
  assert_equal "W", value_of("East_Asian_Width", 0x4E00)
  assert_equal "F", value_of("East_Asian_Width", 0xFF21)
  assert_equal "Na", value_of("East_Asian_Width", "A".ord)
  assert_equal "N", value_of("East_Asian_Width", 0x00A0)
  assert_equal "A", value_of("East_Asian_Width", 0x00B1)
  assert_equal "Other", value_of("Grapheme_Cluster_Break", "a".ord)
  assert_equal "Regional_Indicator", value_of("Grapheme_Cluster_Break", 0x1F1E6)
  assert_equal "Extend", value_of("Grapheme_Cluster_Break", 0x0301)
  assert_equal "ALetter", value_of("Word_Break", "a".ord)
  assert_equal "MidNumLet", value_of("Word_Break", ".".ord)
  assert_equal "ATerm", value_of("Sentence_Break", ".".ord)
  assert_equal "SP", value_of("Line_Break", " ".ord)
  assert_equal "ID", value_of("Line_Break", 0x4E00)
  assert_equal "BK", value_of("Line_Break", 0x000B)
  assert_equal "Linker", value_of("Indic_Conjunct_Break", 0x094D)
  assert_equal "Consonant", value_of("Indic_Conjunct_Break", 0x0915)
  assert_equal "Extend", value_of("Indic_Conjunct_Break", 0x0301)
  assert_equal "True", value_of("Extended_Pictographic", 0x1F600)
  assert_equal "False", value_of("Extended_Pictographic", "a".ord)
  assert_equal "True", value_of("Ideographic", 0x4E00)
  assert_equal "True", value_of("Cased", "a".ord)
  assert_equal "True", value_of("Case_Ignorable", 0x0301)
  assert_equal "True", value_of("Lowercase", "a".ord)
  assert_equal "True", value_of("Uppercase", "A".ord)
  assert_equal "True", value_of("Soft_Dotted", "i".ord)
  assert_equal "True", value_of("Logical_Order_Exception", 0x0E40)
end

check("unicode-properties honor the UCD @missing defaults") do
  # DerivedLineBreak.txt @missing ranges: unassigned code points default to
  # the declared value (the bake fills gaps with these, not with XX).
  assert_equal "ID", value_of("Line_Break", 0x1FFFD)  # 1FC00..1FFFD Ideographic
  assert_equal "ID", value_of("Line_Break", 0x1FC00)
  assert_equal "ID", value_of("Line_Break", 0xFA6E)   # F900..FAFF Ideographic
  assert_equal "ID", value_of("Line_Break", 0x1F02C)  # 1F000..1F7FF Ideographic
  assert_equal "ID", value_of("Line_Break", 0x1FA58)  # 1F900..1FAFF Ideographic
  assert_equal "ID", value_of("Line_Break", 0x2A6E0)  # 20000..2FFFD Ideographic
  assert_equal "ID", value_of("Line_Break", 0x3134B)  # 30000..3FFFD Ideographic
  assert_equal "ID", value_of("Line_Break", 0x3FFFD)
  assert_equal "PR", value_of("Line_Break", 0x20C5)   # 20A0..20CF Prefix_Numeric
  assert_equal "PR", value_of("Line_Break", 0x20CF)
  # explicit rows win over the range defaults
  assert_equal "EB", value_of("Line_Break", 0x1F64B)  # assigned inside 1F000..1F7FF
  assert_equal "PR", value_of("Line_Break", 0x20A0)   # CURRENCY SIGN, explicit
  assert_equal "XX", value_of("Line_Break", 0x0378)   # outside any range default
  # DerivedEastAsianWidth.txt @missing: the CJK ranges default to Wide
  assert_equal "W", value_of("East_Asian_Width", 0xFA6E)
  assert_equal "W", value_of("East_Asian_Width", 0x2A6E0)
  assert_equal "W", value_of("East_Asian_Width", 0x3FFFD)
  assert_equal "N", value_of("East_Asian_Width", 0x1FFFD) # not a Wide range
  # the global @missing defaults of the remaining value tables
  assert_equal "Other", value_of("Grapheme_Cluster_Break", 0x0378)
  assert_equal "Other", value_of("Word_Break", 0x0378)
  assert_equal "Other", value_of("Sentence_Break", 0x0378)
  assert_equal "Unknown", value_of("Script", 0x0378)
  assert_equal "0", value_of("Canonical_Combining_Class", 0x0378)
  assert_equal "Cn", value_of("General_Category", 0x0378)
  assert_equal "No_Block", value_of("Block", 0x2FE0)
  assert_equal "None", value_of("Indic_Conjunct_Break", 0x0378)
end

check("unicode-properties general-category groups and aliases") do
  groups = PROPS["properties"]["General_Category"]
  assert groups["L"].any? { |lo, hi| "a".ord.between?(lo, hi) }
  assert groups["L"].any? { |lo, hi| "A".ord.between?(lo, hi) }
  assert !groups["L"].any? { |lo, hi| "1".ord.between?(lo, hi) }
  assert groups["N"].any? { |lo, hi| "1".ord.between?(lo, hi) }

  pa = PROPS["property_aliases"]
  va = PROPS["value_aliases"]
  assert_equal "General_Category", pa["gc"]
  assert_equal "Line_Break", pa["lb"]
  assert_equal "Extended_Pictographic", pa["ExtPict"]
  assert_equal "Mn", va["General_Category"]["Nonspacing_Mark"]
  assert_equal "L", va["General_Category"]["Letter"]
  assert_equal "Z", va["General_Category"]["Separator"]
  assert_equal "AL", va["Line_Break"]["Alphabetic"]
  assert_equal "ID", va["Line_Break"]["Ideographic"]
  assert_equal "230", va["Canonical_Combining_Class"]["Above"]
  assert_equal "0", va["Canonical_Combining_Class"]["Not_Reordered"]
  assert_equal "240", va["Canonical_Combining_Class"]["Iota_Subscript"]
  assert_equal "Latin", va["Script"]["Latn"]
  assert_equal "Han", va["Script"]["Hani"]
  assert_equal "ALetter", va["Word_Break"]["LE"]
  assert_equal "F", va["East_Asian_Width"]["Fullwidth"]
  assert_equal "Basic Latin", va["Block"]["Basic Latin"]
  assert_equal "Basic Latin", va["Block"]["Basic_Latin"]

  assert_equal ["General_Category", "L"],
               resolve_property_expression("gc=L")
  assert_equal ["General_Category", "L"],
               resolve_property_expression("Letter")
  assert_equal ["Line_Break", "AL"],
               resolve_property_expression("Line_Break=Alphabetic")
  assert_equal ["Canonical_Combining_Class", "230"],
               resolve_property_expression("ccc=Above")
  assert_equal ["Script", "Hiragana"],
               resolve_property_expression("Hiragana")
  assert_equal ["Extended_Pictographic", "True"],
               resolve_property_expression("Extended_Pictographic=True")
  assert_equal ["Ideographic", "True"],
               resolve_property_expression("Ideographic")
  assert_equal ["Lowercase", "True"],
               resolve_property_expression("Lowercase")
  assert_equal ["General_Category", "M"],
               resolve_property_expression("Mark")
end

check("every Unicode property reference in the baked CLDR rules resolves") do
  texts = []
  SEG_RULES["rulesets"].each_value do |section|
    section["variables"].each { |v| texts << v["definition"] }
    section["rules"].each { |r| texts << r["rule"] }
  end
  SEG_RULES["locales"].each_value do |kinds|
    kinds.each_value do |section|
      (section["variables"] || []).each { |v| texts << v["definition"] }
      (section["rules"] || []).each { |r| texts << r["rule"] }
    end
  end
  TRANSFORMS["transforms"].each { |t| texts << t["rule"] }

  tokens = []
  texts.each do |text|
    text.scan(/\\[pP]\{\^?([^}]+)\}/) { |m| tokens << m[0] }
    text.scan(/\[:([^:\]]+):\]/) do |m|
      inner = m[0]
      inner = inner[1..] if inner.start_with?("^")
      tokens << inner unless inner.empty?
    end
  end
  assert tokens.uniq.size > 60, "expected the CLDR rules to reference many properties, got #{tokens.uniq.size}"
  tokens.uniq.each do |inner|
    resolve_property_expression(inner)
  end
end

check("segmentation-rules carries the four ordered root chains") do
  rulesets = SEG_RULES["rulesets"]
  assert_equal %w[grapheme word sentence line], rulesets.keys
  assert_equal "GraphemeClusterBreak", rulesets["grapheme"]["type"]
  assert_equal "WordBreak", rulesets["word"]["type"]
  assert_equal "SentenceBreak", rulesets["sentence"]["type"]
  assert_equal "LineBreak", rulesets["line"]["type"]
  # CLDR source order (priority order) — not the sorted cldr-json projection.
  assert_equal "3", rulesets["grapheme"]["rules"].first["id"]
  assert_equal "$CR × $LF", rulesets["grapheme"]["rules"].first["rule"]
  assert_equal %w[3 4 5 6 7 8 9 9.1 9.2 9.3 11 12 13], rulesets["grapheme"]["rules"].map { |r| r["id"] }
  assert_equal "4", rulesets["line"]["rules"].first["id"]
  assert_equal "$BK ÷", rulesets["line"]["rules"].first["rule"]
  assert rulesets["grapheme"]["variables"].any? { |v| v["id"] == "$CR" && v["definition"] == "\\p{Grapheme_Cluster_Break=CR}" }
  # GB9c carries the Unicode 18 final text (rhoella/rhoella-cldr#177); the
  # CLDR 49.1 pre-revision form is recorded in the overrides block (pinned below).
  assert rulesets["grapheme"]["rules"].any? do |r|
    r["id"] == "9.3" &&
      r["rule"] == '\p{Indic_Conjunct_Break=Linker} \p{Indic_Conjunct_Break=Extend}* × \p{Indic_Conjunct_Break=Consonant}'
  end
  assert_equal %w[el en-US-POSIX ja zh zh-Hant], SEG_RULES["locales"].keys
  assert_equal %w[13.3 13.4], SEG_RULES["locales"]["ja"]["word"]["rules"].map { |r| r["id"] }
  assert_equal "$Hiragana × $Hiragana", SEG_RULES["locales"]["ja"]["word"]["rules"].first["rule"]
  assert_equal 4, SEG_RULES["locales"]["ja"]["word"]["variables"].size
  assert_equal "[[$STerm] [\\u003B \\u037E]]", SEG_RULES["locales"]["el"]["sentence"]["variables"].first["definition"]
  assert_equal "segmentations.json", SEG_RULES["suppressions_artifact"]
  assert_equal "unicode-properties.json", SEG_RULES["properties_artifact"]
end

check("transforms carries every CLDR transform with a consistent alias index") do
  list = TRANSFORMS["transforms"]
  assert_equal 380, list.size
  ids = list.map { |t| t["id"] }
  assert_equal ids.uniq.size, ids.size, "duplicate transform ids"
  index = TRANSFORMS["aliases"]
  expected = 0
  list.each do |t|
    assert !t["rule"].strip.empty?, "#{t['id']} empty rule"
    t["aliases"].each do |token|
      expected += 1
      assert_equal({ "transform" => t["id"], "direction" => "forward" }, index[token], "alias #{token}")
    end
    t["backward_aliases"].each do |token|
      expected += 1
      assert_equal({ "transform" => t["id"], "direction" => "backward" }, index[token], "backward #{token}")
    end
  end
  assert_equal expected, index.size
  assert_equal 45, list.count { |t| t["direction"] == "both" }
  assert_equal 27, list.count { |t| t["visibility"] == "internal" }
  assert_equal 62, list.count { |t| t.key?("draft") }
end

check("transforms lookup and verbatim rule text") do
  index = TRANSFORMS["aliases"]
  assert_equal({ "transform" => "Cyrillic-Latin", "direction" => "forward" }, index["Cyrillic-Latin"])
  assert_equal({ "transform" => "Cyrillic-Latin", "direction" => "forward" }, index["und-Latn-t-und-cyrl"])
  assert_equal({ "transform" => "Cyrillic-Latin", "direction" => "backward" }, index["Latin-Cyrillic"])
  assert_equal({ "transform" => "Cyrillic-Latin", "direction" => "backward" }, index["und-Cyrl-t-und-latn"])
  assert_equal({ "transform" => "Hiragana-Latin", "direction" => "forward" }, index["Hiragana-Latin"])
  assert_equal({ "transform" => "Han-Latin", "direction" => "forward" }, index["Han-Latin"])
  # an internal both-direction transform without an alias attribute: id = file name,
  # derived backward alias = <target>-<source>
  assert_equal({ "transform" => "Han-Spacedhan", "direction" => "forward" }, index["Han-Spacedhan"])
  assert_equal({ "transform" => "Han-Spacedhan", "direction" => "backward" }, index["Spacedhan-Han"])
  assert_equal({ "transform" => "Amharic-Latin/BGN", "direction" => "forward" }, index["Amharic-Latin/BGN"])

  cyrillic = TRANSFORMS["transforms"].find { |t| t["id"] == "Cyrillic-Latin" }
  assert_equal "Cyrl", cyrillic["source"]
  assert_equal "Latn", cyrillic["target"]
  assert_equal "both", cyrillic["direction"]
  assert_equal "external", cyrillic["visibility"]
  assert cyrillic["rule"].include?("$modprime = ʹ;")
  assert cyrillic["rule"].start_with?("\n# TODO: add remaining characters\n"), "rule text is verbatim"

  hiragana = TRANSFORMS["transforms"].find { |t| t["id"] == "Hiragana-Latin" }
  assert hiragana["rule"].include?(":: NFD ;")
  assert hiragana["rule"].include?(":: Hiragana-Katakana;")
  assert hiragana["rule"].include?(":: Katakana-Latin;")

  draft = TRANSFORMS["transforms"].find { |t| t["id"] == "Amharic-Latin/BGN" }
  assert_equal "contributed", draft["draft"]
  assert_equal "BGN", draft["variant"]
end

# --- unit conversion ------------------------------------------------------------------

def unit(name)
  entry = UNITS["units"][name]
  raise "no unit #{name}" unless entry

  entry
end

def assert_in_delta(expected, actual, delta)
  raise "expected #{expected} ± #{delta}, got #{actual}" unless (expected - actual).abs <= delta
end

check("unit-conversion tables are consistent") do
  units = UNITS["units"]
  quantities = UNITS["quantities"]
  base_units = UNITS["base_units"]
  assert units.size > 150
  quantities.each do |quantity, entry|
    assert_equal quantity, base_units[entry["base_unit"]], "base_units inverse for #{quantity}"
    assert_equal entry["base_unit"], units[entry["base_unit"]]["base_unit"] if units.key?(entry["base_unit"])
  end
  units.each do |name, entry|
    assert base_units.key?(entry["base_unit"]), "#{name} base unit #{entry['base_unit']} names no quantity"
    if entry["special"]
      assert !entry.key?("factor") && !entry.key?("offset"), "#{name} special with factor"
    else
      assert entry["factor"].is_a?(String), "#{name} has no factor"
      assert_match(/\A-?[0-9]+(?:\.[0-9]+)?\z/, entry["factor"])
      assert_match(/\A-?[0-9]+(?:\.[0-9]+)?\z/, entry["offset"]) if entry["offset"]
    end
  end
  assert_equal "beaufort", units["beaufort"]["special"]
  assert_equal "meter-per-second", units["beaufort"]["base_unit"]
  assert_equal "meter", quantities["length"]["base_unit"]
  assert quantities["length"]["simple"]
  assert_equal "kelvin", quantities["temperature"]["base_unit"]
  assert_equal "kilogram", quantities["mass"]["base_unit"]
  assert_equal "cubic-meter", quantities["volume"]["base_unit"]
  assert_equal "meter-per-second", quantities["speed"]["base_unit"]
  assert_equal 3, UNITS["prefixes"]["kilo"]["power10"]
  assert_equal "k", UNITS["prefixes"]["kilo"]["symbol"]
  assert_equal(-6, UNITS["prefixes"]["micro"]["power10"])
  assert_equal 10, UNITS["prefixes"]["kibi"]["power2"]
  assert_equal "inch-ofhg", UNITS["unit_aliases"]["inch-hg"]["replacement"]
  assert_equal "part", UNITS["unit_aliases"]["portion"]["replacement"]
  assert_equal "media", UNITS["usage_aliases"]["music-track"]["replacement"]
  assert UNITS["id_components"]["power"].include?("square")
  assert UNITS["id_components"]["per"].include?("per")
  assert_equal "unit-preferences.json", UNITS["unit_preferences_artifact"]
end

check("unit-conversion evaluated expressions") do
  assert_equal "1609.344", unit("mile")["factor"]
  assert_equal "ft_to_m*5280", unit("mile")["factor_expression"]
  assert_equal "0.3048", unit("foot")["factor"]
  assert_equal "0.0254", unit("inch")["factor"]
  assert_equal "1", unit("meter")["factor"]
  assert_equal "0.001", unit("liter")["factor"]
  assert_equal "0.003785411784", unit("gallon")["factor"]
  assert_equal "0.00180390683696468820435762584523", UNITS["constants"]["sho_to_m3"]["value"]
  assert_equal "0.000016387064", UNITS["constants"]["in3_to_m3"]["value"]
  assert_equal "0.45359237", UNITS["constants"]["lb_to_kg"]["value"]
  assert_equal "3.14159265358979325782644815641", UNITS["constants"]["PI"]["value"]

  celsius = unit("celsius")
  assert_equal "kelvin", celsius["base_unit"]
  assert_equal "1", celsius["factor"]
  assert_equal "273.15", celsius["offset"]
  assert_equal "273.15", celsius["offset_expression"]

  fahrenheit = unit("fahrenheit")
  assert_equal "5/9", fahrenheit["factor_expression"]
  assert_equal "2298.35/9", fahrenheit["offset_expression"]
  assert_in_delta 5.0 / 9.0, fahrenheit["factor"].to_f, 1e-25
  assert_in_delta 2298.35 / 9.0, fahrenheit["offset"].to_f, 1e-12

  # * binds more tightly than /: 1/360*60*60 = 1/(360*60*60) — arc-second = 1/1296000 revolution
  assert_in_delta 1.0 / 1_296_000, unit("arc-second")["factor"].to_f, 1e-15
  # steradian = 1/(4π²) square-revolution
  assert_in_delta 1.0 / (4 * Math::PI**2), unit("steradian")["factor"].to_f, 1e-12
  # knot = 1852/3600 m/s
  assert_in_delta 1852.0 / 3600, unit("knot")["factor"].to_f, 1e-15
end

check("unit-conversion reproduces known conversions") do
  # to base: value * factor + offset; from base: (base - offset) / factor.
  # foot -> inch: 1 foot = 12 inch exactly.
  foot = Rational(unit("foot")["factor"])
  inch = Rational(unit("inch")["factor"])
  assert_equal Rational(12), foot / inch

  # mile -> kilometer: 1 mile = 1.609344 km exact (prefix kilo = 10^3 × meter).
  mile = Rational(unit("mile")["factor"])
  meter = Rational(unit("meter")["factor"])
  kilo = 10**UNITS["prefixes"]["kilo"]["power10"]
  assert_equal Rational("1.609344"), mile / (meter * kilo)

  # 0 °C = 32 °F. Exact via the raw rational expressions 5/9 and 2298.35/9.
  c = unit("celsius")
  f = unit("fahrenheit")
  kelvin = Rational(0) * Rational(c["factor"]) + Rational(c["offset"])
  f_factor = Rational("5/9")
  f_offset = Rational("2298.35/9")
  assert_equal Rational(32), (kelvin - f_offset) / f_factor

  # with the baked 30-digit decimal strings, the same conversion holds to far
  # beyond floating-point precision.
  kelvin_d = 0.0 * c["factor"].to_f + c["offset"].to_f
  f_d = (kelvin_d - f["offset"].to_f) / f["factor"].to_f
  assert_in_delta 32.0, f_d, 1e-12
end

# --- Unicode 18 rule revisions (rhoella/rhoella-cldr#177) ---------------------------

check("segmentation-rules carries the Unicode 18 GB9c rule and its override record") do
  grapheme = SEG_RULES["rulesets"]["grapheme"]
  rule = grapheme["rules"].find { |r| r["id"] == "9.3" }
  assert rule, "grapheme rule 9.3 missing"
  unicode_18_gb9c = '\p{Indic_Conjunct_Break=Linker} \p{Indic_Conjunct_Break=Extend}* × \p{Indic_Conjunct_Break=Consonant}'
  assert_equal unicode_18_gb9c, rule["rule"], "GB9c carries the Unicode 18 final text"

  ov = (SEG_RULES["overrides"] || []).find { |o| o["ruleset"] == "grapheme" && o["rule_id"] == "9.3" }
  assert ov, "no override record for grapheme 9.3"
  assert_equal unicode_18_gb9c, ov["unicode_rule"], "override unicode_rule matches the baked rule"
  cldr_rule = "$LinkingConsonant $ConjunctExtender* $ConjunctLinker $ConjunctExtender* × $LinkingConsonant"
  assert_equal cldr_rule, ov["cldr_rule"], "override records the CLDR 49.1 pre-revision text"
  assert ov["source"].include?("UAX #29") && ov["source"].include?("187-C47"),
         "override source names the Unicode change: #{ov['source'].inspect}"

  # the CLDR-side variables stay verbatim; the override uses property escapes directly
  vars = grapheme["variables"].to_h { |v| [v["id"], v["definition"]] }
  assert_equal '\p{Indic_Conjunct_Break=Linker}', vars["$ConjunctLinker"]
  assert_equal '\p{Indic_Conjunct_Break=Consonant}', vars["$LinkingConsonant"]
end

check("line rules and Line_Break properties carry the Unicode 18 revisions [187-C45] / [187-C46]") do
  line = SEG_RULES["rulesets"]["line"]
  lb12a = line["rules"].find { |r| r["id"] == "12.1" }
  assert lb12a, "line rule 12.1 missing"
  # UAX #14 rev 57 LB12a [187-C46]: [^SP HY HH] × GL — BA is no longer
  # excluded, so BA followed by GL does not break. CLDR 49.1's rule 12.1
  # carries the pre-revision form ([^ $SP $BA $HY $HH] × $GL); the
  # override replaces it (rhoella/rhoella-cldr#179).
  assert_equal "[^ $SP $HY $HH] × $GL", lb12a["rule"], "LB12a carries the Unicode 18 final text (no break between BA and GL)"

  ov = (SEG_RULES["overrides"] || []).find { |o| o["ruleset"] == "line" && o["rule_id"] == "12.1" }
  assert ov, "no override record for line 12.1"
  assert_equal "[^ $SP $HY $HH] × $GL", ov["unicode_rule"], "LB12a override unicode_rule matches the baked rule"
  assert_equal "[^ $SP $BA $HY $HH] × $GL", ov["cldr_rule"], "LB12a override records the CLDR 49.1 pre-revision text"
  assert ov["source"].include?("UAX #14") && ov["source"].include?("187-C46"),
         "LB12a override source names the Unicode change: #{ov['source'].inspect}"

  assert_equal "BA", value_of("Line_Break", 0x2012), "U+2012 FIGURE DASH is BA"
  assert_equal "BA", value_of("Line_Break", 0x2013), "U+2013 EN DASH is BA"
  assert_equal "HH", value_of("Line_Break", 0x00AD), "U+00AD SOFT HYPHEN is HH"
  assert_equal "IS", value_of("Line_Break", 0x00B7), "U+00B7 MIDDLE DOT is IS"
  assert_equal "IS", value_of("Line_Break", 0x0387), "U+0387 GREEK ANO TELEIA is IS"
end

check("Indic_Conjunct_Break carries the UCD 18.0.0 derived values") do
  assert_equal "Consonant", value_of("Indic_Conjunct_Break", 0x0915), "U+0915 DEVANAGARI KA is Consonant"
  assert_equal "Linker", value_of("Indic_Conjunct_Break", 0x094D), "U+094D DEVANAGARI VIRAMA is Linker"
  assert_equal "Extend", value_of("Indic_Conjunct_Break", 0x093C), "U+093C DEVANAGARI NUKTA is Extend"
  assert_equal "None", value_of("Indic_Conjunct_Break", 0x0041), "U+0041 A is None"
end

# --- the UAX #14/#29 break-DFA tables (L2/26-135, PRI #555, #179) ------------------

# UAX #44 loose matching of a property name/value token (case, spaces,
# underscores and hyphens ignored — the DFA symbol sets spell
# `[:LineBreak = Complex_Context:]` beside `\p{Line_Break=Quotation}`).
def loose_key(map, token)
  return token if map.key?(token)

  norm = ->(s) { s.downcase.gsub(/[\s_-]/, "") }
  map.keys.find { |k| norm.call(k) == norm.call(token) }
end

# Resolve a \p{...} / [:...:] property reference (the DFA spelling) to
# [canonical property, canonical value].
def resolve_dfa_property(inner)
  pa = PROPS["property_aliases"]
  va = PROPS["value_aliases"]
  if inner.include?("=")
    p_tok, v_tok = inner.split("=", 2).map(&:strip)
    pkey = loose_key(pa, p_tok)
    raise "unknown DFA property #{p_tok.inspect}" unless pkey

    prop = pa[pkey]
    vkey = loose_key(va[prop] || {}, v_tok)
    canon = vkey ? va[prop][vkey] : v_tok
    raise "unknown DFA value #{prop}=#{v_tok.inspect}" unless PROPS["properties"][prop].key?(canon)

    [prop, canon]
  else
    resolve_property_expression(inner)
  end
end

# Every property reference of a UnicodeSet expression (the \p{...} and
# [:...:] forms; \N{...} character names are not property references).
def dfa_property_refs(expr)
  refs = []
  expr.scan(/\\[pP]\{([^{}]+)\}/) { |m| refs << m[0] }
  expr.scan(/\[:([^:\]]+):\]/) { |m| refs << m[0] }
  refs
end

check("break-dfa.json carries the four Unicode 18.0.0 break DFAs") do
  kinds = BREAK_DFA["kinds"]
  assert_equal %w[grapheme line sentence word], kinds.keys.sort
  expected = {
    "grapheme" => [20, 14, 99],
    "word" => [24, 27, 223],
    "sentence" => [14, 13, 103],
    "line" => [72, 144, 7592],
  }
  expected.each do |kind, (nsym, nstate, ntrans)|
    k = kinds[kind]
    assert_equal nsym, k["symbols"].size, "#{kind} symbols"
    assert_equal nstate, k["states"].size, "#{kind} states"
    assert_equal ntrans, k["transitions"].size, "#{kind} transitions"
    assert_equal "START", k["states"].first["name"], "#{kind} first state is START"
  end
  # the end-of-text symbol per kind (L2/26-135 §9.3.2: "the symbol containing the string eot")
  assert_equal "eot", kinds["grapheme"]["eot_symbol"]
  assert_equal "eot", kinds["word"]["eot_symbol"]
  assert_equal "Sep|eot", kinds["sentence"]["eot_symbol"]
  assert_equal "BK|NL|eot", kinds["line"]["eot_symbol"]
  # the line DFA's lookahead ("ZW / CM", ZWJ no-break-before-CM)
  line = kinds["line"]
  la_states = line["states"].select { |s| s["lookahead"] }
  assert_equal ["ZW / CM"], la_states.map { |s| s["lookahead"] }.uniq
  acc = line["states"].select { |s| !%w[Yes No].include?(s["accepting"]) }
  assert_equal ["ZW / CM"], acc.map { |s| s["accepting"] }.uniq
  # the word break types and the dictionary-symbol fallbacks (complex-context scripts)
  assert_equal ["Letter", "Number"], kinds["word"]["states"].map { |s| s["break_type"] }.compact.uniq.sort
  assert_equal ["Nonterminated"], kinds["sentence"]["states"].map { |s| s["break_type"] }.compact.uniq
  assert_equal ["Mandatory"], line["states"].map { |s| s["break_type"] }.compact.uniq
  fb = kinds["line"]["symbols"].select { |s| s["fallback"] }.to_h { |s| [s["name"], s["fallback"]] }
  assert_equal({ "SAmMnmMc" => "AImEastAsian|ALmEastAsianmDottedCircle|SG|XXmExtPictUnassigned",
                 "SA_Mn|SA_Mc" => "CM" }, fb)
  # the line shadow symbols (string-only definitions, never encountered untailored)
  shadows = line["symbols"].select { |s| s["strings"].include?("EAST_ASIAN_LOOSE_IN") }
  assert_equal 1, shadows.size
  assert_equal "[[{EAST_ASIAN_LOOSE_IN}]]", shadows.first["set"]
end

check("break-dfa.json tailorings carry the CSS line-break and Greek sentence mappings") do
  t = BREAK_DFA["tailorings"]
  assert_equal({ "line" => %w[cj loose loose_cj normal normal_cj], "sentence" => ["el"] },
               { "line" => t["line"].keys.sort, "sentence" => t["sentence"].keys.sort })
  assert_equal [2, 4, 16, 1, 4], %w[cj loose loose_cj normal normal_cj].map { |k| t["line"][k].size }
  assert_equal 1, t["sentence"]["el"].size
  assert_equal({ "from" => "\\p{lb=CJ}", "to" => "[あ]" }, t["line"]["normal"].first)
  # the shadow-symbol tailorings: line classes mapped onto the line DFA's shadow symbols
  loose = t["line"]["loose"]
  assert(loose.any? { |m| m["from"] == "[[:lb=IN:] - [\\p{ea=F}\\p{ea=W}\\p{ea=H}]]" && m["to"] == "[{NON_EAST_ASIAN_LOOSE_IN}]" },
         "loose maps non-East-Asian IN onto the NON_EAST_ASIAN_LOOSE_IN shadow symbol")
  loose_cj = t["line"]["loose_cj"]
  assert loose_cj.any? { |m| m["from"] == "[:lb=HH:]" && m["to"] == "[{LOOSE_HYPHEN}]" },
         "loose_cj maps HH onto the LOOSE_HYPHEN shadow symbol"
  # the Greek sentence tailoring: \N{SEMICOLON} (U+003B) and \N{GREEK QUESTION MARK} (U+037E) → [?]
  el = t["sentence"]["el"].first
  assert_equal "[\\N{SEMICOLON} \\N{GREEK QUESTION MARK}]", el["from"]
  assert_equal "[?]", el["to"]
end

check("every break-DFA property reference resolves against unicode-properties.json") do
  kinds = BREAK_DFA["kinds"]
  kinds.each do |kind, entry|
    entry["symbols"].each do |sym|
      refs = dfa_property_refs(sym["set"])
      if refs.empty?
        # only the string-only definitions carry no property reference: the end-of-text
        # symbol ([[{eot}]]) and the line shadow symbols ([[{NAME}]])
        assert sym["strings"].any?, "#{kind} symbol #{sym['name']} carries no property reference"
        next
      end

      refs.each do |ref|
        prop, val = resolve_dfa_property(ref)
        assert PROPS["properties"][prop].key?(val), "#{kind} #{sym['name']}: #{prop}=#{val} missing"
      end
    end
  end
  BREAK_DFA["tailorings"].each do |kind, map|
    map.each do |key, list|
      list.each do |m|
        [m["from"], m["to"]].each do |expr|
          next if expr.gsub(/\\N\{[^}]+\}/, "").include?("\\N{") == false &&
                  dfa_property_refs(expr.gsub(/\\N\{[^}]+\}/, "")).empty?

          dfa_property_refs(expr.gsub(/\\N\{[^}]+\}/, "")).each do |ref|
            prop, val = resolve_dfa_property(ref)
            assert PROPS["properties"][prop].key?(val), "tailoring #{kind}/#{key}: #{prop}=#{val} missing"
          end
        end
      end
    end
  end
  # the concrete lookups the DFAs depend on
  assert_equal ["Line_Break", "QU"], resolve_dfa_property("Line_Break=Quotation")
  assert_equal ["Line_Break", "SA"], resolve_dfa_property("LineBreak = Complex_Context") # loose-matched name
  assert_equal ["East_Asian_Width", "W"], resolve_dfa_property("ea=W")
  assert_equal ["General_Category", "Cn"], resolve_dfa_property("gc=Cn")
  assert_equal ["Extended_Pictographic", "True"], resolve_dfa_property("Extended_Pictographic=True")
  assert_equal ["Word_Break", "ALetter"], resolve_dfa_property("Word_Break=ALetter")
  assert_equal ["Grapheme_Cluster_Break", "Extend"], resolve_dfa_property("Grapheme_Cluster_Break=Extend")
  assert_equal ["Indic_Conjunct_Break", "Linker"], resolve_dfa_property("Indic_Conjunct_Break=Linker")
  assert_equal ["Script", "Hiragana"], resolve_dfa_property("Hiragana")
end

finish!
