# frozen_string_literal: true

# The CLDR supplementary register bake tests (rhoella/rhoella-cldr#191):
# the six CLDR 49.1 supplemental artifacts — script-metadata.json,
# territory-info.json, primary-zones.json, calendar-data.json,
# code-mappings.json, language-groups.json.
#
# Pins: the manifest seals and counts (184 scripts, 258 territories with
# 1,630 language records, 11 primary zones, 18 calendars with 29 eras,
# 492 code mappings, 116 language groups with 6,278 member codes and 6,292
# memberships), spot values, sortedness, the reverse index consistency,
# and the subset builder carrying the families.
#
#   ruby test/test_supplementary_register.rb

require_relative "test_helper"
require "json"
require "tmpdir"

REPO = TestHelper::REPO_ROOT
DATA = File.join(REPO, "data")
MANIFEST = JSON.parse(File.read(File.join(DATA, "manifest.json")))

def artifact(name)
  JSON.parse(File.read(File.join(DATA, name)))
end

SCRIPTS = artifact("script-metadata.json")
TERRITORIES = artifact("territory-info.json")
ZONES = artifact("primary-zones.json")
CALENDARS = artifact("calendar-data.json")
CODES = artifact("code-mappings.json")
GROUPS = artifact("language-groups.json")

check("the six register artifacts are sealed with the CLDR release") do
  %w[script-metadata.json territory-info.json primary-zones.json
     calendar-data.json code-mappings.json language-groups.json].each do |name|
    assert MANIFEST["artifacts"].key?(name), "#{name} is not sealed"
    assert_equal MANIFEST["cldr_release"], artifact(name)["cldr_release"], "#{name} cldr_release"
  end
end

check("the register artifacts carry the pinned counts") do
  assert_equal 184, SCRIPTS["scripts"].size, "scripts"
  assert_equal 258, TERRITORIES["territories"].size, "territories"
  assert_equal 1630, TERRITORIES["territories"].values.sum { |t| t["languages"].size }, "language records"
  assert_equal 11, ZONES["zones"].size, "primary zones"
  assert_equal 18, CALENDARS["calendars"].size, "calendars"
  assert_equal 29, CALENDARS["calendars"].values.sum { |c| c["eras"].size }, "era records"
  assert_equal 492, CODES["mappings"].size, "code mappings"
  assert_equal 116, GROUPS["groups"].size, "language groups"
  assert_equal 6278, GROUPS["by_language"].size, "language-group member codes"
  assert_equal 6292, GROUPS["groups"].values.sum(&:size), "language-group memberships"
end

check("script-metadata.json pins the script facts") do
  scripts = SCRIPTS["scripts"]
  latn = scripts["Latn"]
  assert_equal 2, latn["rank"], "Latn rank"
  assert_equal "1.1", latn["age"], "Latn age"
  assert_equal "L", latn["sample_char"], "Latn sample"
  assert_equal "RECOMMENDED", latn["id_usage"], "Latn id_usage"
  assert_equal "NO", latn["rtl"], "Latn rtl"
  assert_equal "YES", latn["has_case"], "Latn has_case"
  assert_equal "IT", latn["origin_country"], "Latn origin"
  assert_equal "en", latn["likely_language"], "Latn likely language"
  arab = scripts["Arab"]
  assert_equal "YES", arab["rtl"], "Arab rtl"
  assert_equal "NO", arab["has_case"], "Arab has_case"
  assert_equal scripts.keys, scripts.keys.sort, "scripts sorted"
  scripts.each do |code, rec|
    assert_match(/\A[A-Za-z]{4}\z/, code)
    assert_equal %w[rank age sample_char id_usage rtl lb_letters has_case shaping_req ime density
                    origin_country likely_language], rec.keys, "#{code} key order"
    assert_match(/\A\d+\.\d+\z/, rec["age"], "#{code} age shape")
  end
end

check("territory-info.json pins the territory records") do
  terrs = TERRITORIES["territories"]
  de = terrs["DE"]
  assert_equal 84_119_100, de["population"], "DE population"
  assert_equal 5_230_000_000_000, de["gdp"], "DE gdp"
  assert_equal 99.0, de["literacy_percent"], "DE literacy"
  assert_equal({ "population_percent" => 91.0, "official_status" => "official" }, de["languages"]["de"], "DE languages de")
  assert_equal 17.0, de["languages"]["bar"]["population_percent"], "DE bar"
  assert_equal 5.0, de["languages"]["bar"]["writing_percent"], "DE bar writing"
  assert_equal 341_963_000, terrs["US"]["population"], "US population"
  assert_equal({ "population" => 0, "gdp" => 0, "literacy_percent" => 0.0, "languages" => {} },
               terrs["ZZ"], "ZZ unknown region")
  assert_equal terrs.keys, terrs.keys.sort, "territories sorted"
  terrs.each do |code, rec|
    assert_equal %w[population gdp literacy_percent languages], rec.keys, "#{code} key order"
    assert rec["population"].is_a?(Integer) && rec["population"] >= 0, "#{code} population int"
    assert rec["languages"].keys == rec["languages"].keys.sort, "#{code} languages sorted"
  end
end

check("primary-zones.json pins the eleven territories") do
  zones = ZONES["zones"]
  assert_equal "Europe/Berlin", zones["DE"], "DE zone"
  assert_equal "America/Santiago", zones["CL"], "CL zone"
  assert !zones.key?("JP"), "JP is not one of the 11"
  assert !zones.key?("US"), "US is not one of the 11"
  assert_equal zones.keys, zones.keys.sort, "zones sorted"
end

check("calendar-data.json pins the calendar metadata") do
  cals = CALENDARS["calendars"]
  greg = cals["gregorian"]
  assert_equal "solar", greg["calendar_system"], "gregorian system"
  assert_equal [{ "code" => "bce", "end" => "0-12-31", "aliases" => ["bc"] },
                { "code" => "ce", "start" => "1-01-01", "aliases" => ["ad"] }], greg["eras"], "gregorian eras"
  assert_equal [], cals["generic"]["eras"], "generic eras empty"
  assert !cals["generic"].key?("calendar_system"), "generic has no system"
  japanese = cals["japanese"]
  assert_equal({ "calendar" => "gregorian" }, japanese["inherit_eras"], "japanese inherit")
  assert_equal 5, japanese["eras"].size, "japanese eras"
  assert_equal "meiji", japanese["eras"][0]["code"], "first japanese era"
  assert_equal "1868-10-23", japanese["eras"][0]["start"], "meiji start"
  assert_equal cals.keys, cals.keys.sort, "calendars sorted"
end

check("code-mappings.json pins the territory and currency codes") do
  mappings = CODES["mappings"]
  assert_equal({ "alpha3" => "AND", "fips10" => "AN", "numeric" => "020" }, mappings["AD"], "AD")
  assert_equal({ "alpha3" => "AAA", "numeric" => "958" }, mappings["AA"], "AA")
  assert_equal({ "numeric" => "840" }, mappings["USD"], "USD")
  assert_equal({ "numeric" => "8" }, mappings["ALL"], "ALL (currency numeric unpadded)")
  assert_equal({}, mappings["EA"], "EA empty")
  assert_equal({}, mappings["IC"], "IC empty")
  assert_equal mappings.keys, mappings.keys.sort, "mappings sorted"
  assert_equal %w[EA IC], mappings.select { |_, r| r.empty? }.keys.sort, "the empty records"
  three = mappings.keys.select { |k| k.size == 3 }
  assert_equal 183, three.size, "3-letter (currency) keys"
  three.each { |k| assert_equal ["numeric"], mappings[k].keys, "#{k} numeric only" }
end

check("language-groups.json pins the groups and the reverse index") do
  groups = GROUPS["groups"]
  by = GROUPS["by_language"]
  assert_equal %w[gme gmq gmw], groups["gem"], "gem"
  assert_equal ["gmw"], by["en"], "en groups"
  assert groups["aav"].include?("bbh"), "aav includes bbh"
  assert_equal 23, groups["aav"].size, "aav size"
  assert_equal groups.keys, groups.keys.sort, "groups sorted"
  groups.each_value { |members| assert_equal members, members.sort, "members sorted" }
  # the reverse index is the exact inverse of groups
  rebuilt = {}
  groups.each { |group, members| members.each { |m| (rebuilt[m] ||= []) << group } }
  rebuilt = rebuilt.keys.sort.to_h { |m| [m, rebuilt[m].sort] }
  assert_equal rebuilt, by, "by_language is the exact inverse"
  assert_equal by.keys, by.keys.sort, "by_language sorted"
end

check("the subset builder carries the supplementary register families") do
  Dir.mktmpdir("rhoella-cldr-register-subset-") do |dir|
    out = File.join(dir, "subset")
    stdout, stderr, status = TestHelper.run_tool(
      "subset_package.rb", "--out", out,
      "--locales", "en", "--families", "script-metadata,primary-zones,plural-rules"
    )
    assert status.success?, "subset build failed: #{stderr}"
    manifest = JSON.parse(File.read(File.join(out, "manifest.json")))
    %w[script-metadata.json primary-zones.json].each do |name|
      assert manifest["artifacts"].key?(name), "#{name} missing from the subset"
      assert_equal MANIFEST["artifacts"][name]["sha256"],
                   manifest["artifacts"][name]["sha256"], "#{name} seal entry copied verbatim"
    end
    assert_match(/^subset: 3 artifacts/, stdout)
    _o, err, st = TestHelper.run_tool("verify_cldr.rb", out)
    assert st.success?, "subset verify failed: #{err}"
  end
end

finish!
