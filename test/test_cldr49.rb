# frozen_string_literal: true

# The CLDR 49 data bake tests (rhoella/rhoella-cldr#176, #180): the
# CLDR 49 date/time additions (ordinal-day patterns day_of_months,
# append_items, numeric_separators, placeholder_boundary_spacing), the
# nested-bracket display-name replacement, the alt-utc GMT forms, the
# client path-coverage data (client-coverage.json) and the CLDR 49.1
# audit assertions (new units, new plural/ordinal rules, expanded RBNF
# spellout rules, the pre-Meiji Japanese-era removal).
#
#   ruby test/test_cldr49.rb

require "json"
require "tmpdir"
require_relative "test_helper"

DATA = File.join(TestHelper::REPO_ROOT, "data")
MANIFEST = JSON.parse(File.read(File.join(DATA, "manifest.json")))
LOCALES = MANIFEST["locales"]
LEVELS = %w[core basic moderate modern comprehensive].freeze

def artifact49(rel)
  JSON.parse(File.read(File.join(DATA, rel)))
end

# --- #176: the CLDR 49 date/time additions ------------------------------------------

check("date-formats carries the CLDR 49 ordinal-day patterns (day_of_months, Technical Preview)") do
  en = artifact49("date-formats/en.json")
  dom = en["day_of_months"]
  assert dom.is_a?(Hash), "en has no day_of_months"
  assert_equal %w[few one other two], dom["format"]["abbreviated"].keys.sort, "en ordinal-day categories"
  assert_equal("{0}th", dom["format"]["abbreviated"]["other"])
  assert_equal("{0}st", dom["format"]["abbreviated"]["one"])
  assert_equal("{0}nd", dom["format"]["abbreviated"]["two"])
  assert_equal("{0}rd", dom["format"]["abbreviated"]["few"])

  fr = artifact49("date-formats/fr.json")
  assert_equal({ "one" => "{0}er", "other" => "{0}" }, fr["day_of_months"]["format"]["abbreviated"],
               "fr ordinal-day patterns")

  uk = artifact49("date-formats/uk.json")
  assert_equal %w[few other], uk["day_of_months"]["format"]["abbreviated"].keys.sort, "uk ordinal-day categories"

  # only the nineteen CLDR locales carrying the gregorian dayOfMonths data get the field
  with_dom = LOCALES.select { |locale| artifact49("date-formats/#{locale}.json").key?("day_of_months") }
  assert_equal %w[en en-001 en-150 en-AU en-CA en-GB en-IE en-IN en-NZ en-SG en-US en-ZA
                  fr fr-BE fr-CA fr-CH ka mk uk].sort, with_dom.sort, "the locales carrying day_of_months"
  assert !artifact49("date-formats/ja.json").key?("day_of_months"), "ja must not carry day_of_months"
end

check("date-formats carries append_items and numeric_separators on every baked locale") do
  expected_keys = %w[Date-Timezone Day Day-Of-Week Era Hour Minute Month Quarter Second
                     Time-Day-Of-Week Timezone Week Year]
  LOCALES.each do |locale|
    doc = artifact49("date-formats/#{locale}.json")
    ai = doc["append_items"]
    assert ai.is_a?(Hash), "#{locale}: append_items missing"
    assert_equal expected_keys.sort, ai.keys.sort, "#{locale}: append_items keys"
    assert ai.values.all? { |v| v.is_a?(String) && !v.empty? }, "#{locale}: append_items values"
    ns = doc["numeric_separators"]
    assert ns.is_a?(Hash), "#{locale}: numeric_separators missing"
    assert ns["numeric_date_separator"].is_a?(String) && !ns["numeric_date_separator"].empty?,
           "#{locale}: numeric_date_separator"
    assert ns["numeric_time_separator"].is_a?(String) && !ns["numeric_time_separator"].empty?,
           "#{locale}: numeric_time_separator"
  end
  en = artifact49("date-formats/en.json")
  assert_equal("{0} {1}", en["append_items"]["Date-Timezone"])
  assert_equal({ "numeric_date_separator" => "/", "numeric_time_separator" => ":" }, en["numeric_separators"])
  de = artifact49("date-formats/de.json")
  assert_equal({ "numeric_date_separator" => ".", "numeric_time_separator" => ":" }, de["numeric_separators"])
end

check("date-formats carries the CLDR 49 placeholderBoundarySpacing record on every baked locale") do
  expected = [{ "scopes" => "datetime", "type" => "digit-digit", "spacing" => " " }]
  LOCALES.each do |locale|
    recs = artifact49("date-formats/#{locale}.json")["placeholder_boundary_spacing"]
    assert_equal expected, recs, "#{locale}: placeholder_boundary_spacing"
  end
end

check("display-names carries the nested-bracket replacement on every baked locale") do
  expected = { "(" => "[", "（" => "［", ")" => "]", "）" => "］" }
  LOCALES.each do |locale|
    doc = artifact49("display-names/#{locale}.json")
    assert_equal expected, doc["nested_bracket_replacement"], "#{locale}: nested_bracket_replacement"
  end
end

check("time-zones formats carry the CLDR 49 alt-utc GMT forms on every baked locale") do
  LOCALES.each do |locale|
    formats = artifact49("time-zones/#{locale}.json")["formats"]
    assert formats["gmt_format_alt_utc"].is_a?(String) && !formats["gmt_format_alt_utc"].empty?,
           "#{locale}: gmt_format_alt_utc"
    assert formats["gmt_unknown_format_alt_utc"].is_a?(String) && !formats["gmt_unknown_format_alt_utc"].empty?,
           "#{locale}: gmt_unknown_format_alt_utc"
  end
  en = artifact49("time-zones/en.json")["formats"]
  assert_equal("GMT{0}", en["gmt_format"])
  assert_equal("UTC{0}", en["gmt_format_alt_utc"])
  assert_equal("GMT+?", en["gmt_unknown_format"])
  assert_equal("UTC+?", en["gmt_unknown_format_alt_utc"])
  ar = artifact49("time-zones/ar.json")["formats"]
  assert ar["gmt_format_alt_utc"] != ar["gmt_format"], "ar alt-utc form should be the localized UTC form"
end

# --- #176: client path coverage -----------------------------------------------------

CC = artifact49("client-coverage.json")

check("client-coverage.json carries the CLDR 49 pathCoverage data (Tech Preview)") do
  assert_equal("49.1.0", CC["cldr_release"])
  assert_equal(true, CC["tech_preview"])
  assert_equal(LEVELS, CC["levels"])
  assert_equal(551, CC["locales"].size, "pathCoverage locale count")

  root = CC["locales"]["root"]
  assert_equal(nil, root["import"], "root imports nothing")
  en = CC["locales"]["en"]
  assert_equal("root", en["import"], "en imports root")
  assert en["variables"].is_a?(Hash) && !en["variables"].empty?, "en variables"
  assert en["variables"].keys.all? { |name| name.start_with?("%") }, "en variable names carry %"

  available = en["rules"].find do |rule|
    rule["path"] == "//ldml/dates/calendars/calendar[@type]/dateTimeFormats/availableFormats/dateFormatItem[@id]"
  end
  assert available, "en availableFormats dateFormatItem rule missing"
  assert_equal("comprehensive", available["else"])
  assert available["tests"].any? { |t|
    t["when"].any? { |m| m["values"].any? { |v| v.start_with?("%dateFormatItem") } }
  }, "the en rule should exercise a %variable matcher"
  assert_equal("basic", available["tests"].first["level"])

  # ja and zh override the root placeholderBoundarySpacing rule with an
  # unconditional (zero-test) moderate level
  ja = CC["locales"]["ja"]["rules"].find do |rule|
    rule["path"] == "//ldml/characters/placeholderBoundarySpacing[@type][@scopes]"
  end
  assert_equal({ "path" => "//ldml/characters/placeholderBoundarySpacing[@type][@scopes]",
                 "tests" => [], "else" => "moderate" }, ja, "ja placeholderBoundarySpacing override")

  locales = CC["locales"]
  locales.each do |locale, entry|
    assert entry["import"].nil? || locales.key?(entry["import"]), "#{locale}: import target"
    entry["rules"].each do |rule|
      assert rule["path"].start_with?("//ldml/"), "#{locale}: rule path #{rule['path'].inspect}"
      assert LEVELS.include?(rule["else"]), "#{locale}: else #{rule['else'].inspect}"
      assert rule["tests"].is_a?(Array), "#{locale}: tests"
      rule["tests"].each do |test|
        assert LEVELS.include?(test["level"]), "#{locale}: test level #{test['level'].inspect}"
        test["when"].each do |matcher|
          assert matcher["attr"].is_a?(Integer) && matcher["attr"] >= 0, "#{locale}: matcher attr"
          assert [true, false].include?(matcher["not"]), "#{locale}: matcher not"
          assert !matcher["values"].empty?, "#{locale}: matcher values"
        end
      end
    end
  end
end

check("the subset builder carries the client-coverage family") do
  Dir.mktmpdir("cldr49-subset") do |root|
    out = File.join(root, "singleton")
    _stdout, stderr, status = TestHelper.run_tool("subset_package.rb", "--src", "data", "--out", out,
                                                   "--locales", "en", "--families", "client-coverage")
    assert status.success?, "client-coverage subset failed: #{stderr}"
    sub = JSON.parse(File.read(File.join(out, "manifest.json")))
    assert_equal(%w[client-coverage.json], sub["artifacts"].keys)
    assert_equal(551, JSON.parse(File.read(File.join(out, "client-coverage.json")))["locales"].size)

    out2 = File.join(root, "mixed")
    _stdout2, stderr2, status2 = TestHelper.run_tool("subset_package.rb", "--src", "data", "--out", out2,
                                                     "--locales", "en",
                                                     "--families", "client-coverage,date-formats,display-names,time-zones")
    assert status2.success?, "mixed subset failed: #{stderr2}"
    sub2 = JSON.parse(File.read(File.join(out2, "manifest.json")))
    %w[client-coverage.json date-formats/en.json display-names/en.json time-zones/en.json].each do |path|
      assert sub2["artifacts"].key?(path), "the subset carries #{path}"
    end
  end
end

# --- #180: the CLDR 49.1 audit ------------------------------------------------------

check("CLDR 49.1 audit: the new units are baked (poundal, dyne, milliinch / US mil)") do
  en = artifact49("units/en.json")["forms"]
  assert_equal("poundal", en["long"]["force-poundal"]["displayName"])
  assert_equal({ "one" => "{0} poundal", "other" => "{0} poundal" }, en["long"]["force-poundal"]["patterns"])
  assert_equal("dynes", en["long"]["force-dyne"]["displayName"])
  assert_equal("mils", en["long"]["length-milliinch"]["displayName"])
  assert_equal("mil", en["short"]["length-milliinch"]["displayName"])
  LOCALES.each do |locale|
    forms = artifact49("units/#{locale}.json")["forms"]
    %w[long short narrow].each do |form|
      %w[force-poundal force-dyne length-milliinch].each do |unit|
        assert forms[form].key?(unit), "#{locale} #{form} missing #{unit}"
      end
    end
  end
end

check("CLDR 49.1 audit: the new plural and ordinal rules are baked") do
  rules = artifact49("plural-rules.json")
  assert_equal("n % 10 = 1,3 and n % 100 != 11", rules["ordinal"]["es"]["one"], "es ordinal one")
  assert_equal("i % 100 = 2..19", rules["ordinal"]["af"]["few"], "af ordinal few")
  assert_equal("i % 10 = 1 and i % 100 != 11", rules["ordinal"]["bg"]["one"], "bg ordinal one")
  assert_equal("i % 10 = 2 and i % 100 != 12", rules["ordinal"]["bg"]["two"], "bg ordinal two")
  assert_equal("i % 10 = 3,4 and i % 100 != 13,14", rules["ordinal"]["bg"]["few"], "bg ordinal few")
  assert_equal("i = 0 or n = 1", rules["cardinal"]["vi"]["one"], "vi cardinal one")
  assert_equal("i = 1 and v = 0", rules["cardinal"]["gl"]["one"], "gl cardinal one")
  assert_equal("e = 0 and i != 0 and i % 1000000 = 0 and v = 0 or e != 0..5",
               rules["cardinal"]["gl"]["many"], "gl cardinal many")
end

check("CLDR 49.1 audit: the expanded spellout (RBNF) rules are baked") do
  # CLDR 49 added or improved RBNF rules for many locales including
  # Catalan, Italian, Croatian, Greek, Romanian and Ukrainian.
  expected = {
    "ca" => { "SpelloutRules" => 21, "OrdinalRules" => 5, "cardinal_role" => "%spellout-cardinal-masculine" },
    "it" => { "SpelloutRules" => 33, "OrdinalRules" => 3, "cardinal_role" => "%spellout-cardinal-masculine" },
    "hr" => { "SpelloutRules" => 44, "OrdinalRules" => nil, "cardinal_role" => "%spellout-cardinal-masculine" },
    "el" => { "SpelloutRules" => 21, "OrdinalRules" => 1, "cardinal_role" => "%spellout-cardinal-neuter" },
    "ro" => { "SpelloutRules" => 9, "OrdinalRules" => 1, "cardinal_role" => "%spellout-cardinal-masculine" },
    "uk" => { "SpelloutRules" => 54, "OrdinalRules" => 4, "cardinal_role" => "%spellout-cardinal-masculine" },
  }
  expected.each do |locale, spec|
    doc = artifact49("rbnf/#{locale}.json")
    assert_equal(spec["SpelloutRules"], doc["SpelloutRules"].size, "#{locale} SpelloutRules count")
    if spec["OrdinalRules"]
      assert_equal(spec["OrdinalRules"], doc["OrdinalRules"].size, "#{locale} OrdinalRules count")
    end
    assert doc["SpelloutRules"].key?(spec["cardinal_role"]), "#{locale} missing #{spec['cardinal_role']}"
    assert_match(/\ASpelloutRules\//, doc["roles"]["cardinal"], "#{locale} cardinal role")
  end
end

check("CLDR 49.1 audit: the pre-Meiji Japanese era data is gone") do
  eras = artifact49("calendars/ja.json")["japanese"]["eras"]
  assert_equal(%w[232 233 234 235 236], eras["wide"].keys.sort, "japanese eras")
  assert_equal(%w[明治 大正 昭和 平成 令和], eras["wide"].values_at(*%w[232 233 234 235 236]), "era names")
  assert_equal("R", eras["narrow"]["236"], "reiwa narrow")
  assert eras["wide"].keys.all? { |key| key.to_i >= 232 }, "a pre-Meiji era survives"
end

finish!
