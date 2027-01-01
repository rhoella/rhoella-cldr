# frozen_string_literal: true

# The Unicode casing bake tests (rhoella/rhoella-cldr#190): data/casing.json
# — the UCD 18.0.0 full case-mapping data the reference's case_map and its
# ports consume: the simple mappings (UnicodeData.txt fields 12-14), the
# SpecialCasing.txt entries (unconditional + conditional/language) and the
# CaseFolding.txt full/Turkic folding maps.
#
# Pins: the manifest seal and provenance, the exact counts (1,525 simple
# uppercase / 1,508 lowercase / 1,529 titlecase; 120 SpecialCasing entries
# — 104 unconditional + 16 conditional/language; 1,606 default folding +
# 2 Turkic), spot values (ß upper SS, ǅ title self-map, İ lower i+0307,
# the tr/az/lt entries, Final_Sigma, the Lithuanian deletion), sortedness,
# and the subset builder carrying the casing family.
#
#   ruby test/test_casing.rb

require_relative "test_helper"
require "json"
require "tmpdir"

REPO = TestHelper::REPO_ROOT
DATA = File.join(REPO, "data")
MANIFEST = JSON.parse(File.read(File.join(DATA, "manifest.json")))

def artifact(name)
  JSON.parse(File.read(File.join(DATA, name)))
end

CASING = artifact("casing.json")
SIMPLE = CASING["simple"]
SPECIAL = CASING["special"]
FOLD = CASING["folding"]

def cp_int(token)
  m = /\AU\+([0-9A-F]{4,6})\z/.match(token)
  raise "malformed code point #{token.inspect}" unless m

  m[1].to_i(16)
end

check("casing.json is sealed in the manifest and carries provenance") do
  assert MANIFEST["artifacts"].key?("casing.json"), "casing.json is not sealed"
  assert_equal MANIFEST["cldr_release"], CASING["cldr_release"], "cldr_release"
  assert_equal "18.0.0", CASING["unicode_version"]
  files = CASING["source"]["files"]
  assert_equal %w[CaseFolding.txt SpecialCasing.txt UnicodeData.txt], files.keys.sort
  assert_equal "0736451de439ae7baf1425136617da495e09ee5afbe6e394374db7009ea08950",
               files["UnicodeData.txt"]["sha256"]
  assert_equal 2_243_593, files["UnicodeData.txt"]["bytes"]
  assert_equal "8538dea57c184f1ef3783885ea79677b10f6efa06423717157e63712f14d1ad2",
               files["SpecialCasing.txt"]["sha256"]
  assert_equal 17_422, files["SpecialCasing.txt"]["bytes"]
  assert_equal "a004797658a457bec4dc11683e39f69249ea3b595b752dbea6721c4c9f587b0d",
               files["CaseFolding.txt"]["sha256"]
  assert_equal 88_776, files["CaseFolding.txt"]["bytes"]
  files.each_value do |meta|
    assert_match(%r{\Ahttps://www\.unicode\.org/Public/18\.0\.0/ucd/}, meta["url"])
  end
end

check("casing.json carries the UCD 18.0.0 counts") do
  assert_equal 1525, SIMPLE["upper"].size, "simple uppercase mappings"
  assert_equal 1508, SIMPLE["lower"].size, "simple lowercase mappings"
  assert_equal 1529, SIMPLE["title"].size, "simple titlecase mappings"
  assert_equal 120, SPECIAL.size, "SpecialCasing entries"
  unconditional = SPECIAL.count { |e| !e.key?("language") && !e.key?("condition") }
  assert_equal 104, unconditional, "unconditional SpecialCasing entries"
  lang_counts = SPECIAL.select { |e| e["language"] }.group_by { |e| e["language"] }.transform_values(&:size)
  assert_equal({ "az" => 4, "lt" => 7, "tr" => 4 }, lang_counts, "language-specific entries")
  assert_equal 1606, FOLD["default"].size, "default folding entries"
  assert_equal 2, FOLD["turkic"].size, "Turkic folding entries"
end

check("casing.json simple maps pin one-to-one values and the title self-maps") do
  assert_equal "U+0041", SIMPLE["upper"]["U+0061"], "a upper"
  assert_equal "U+0061", SIMPLE["lower"]["U+0041"], "A lower"
  assert_equal "U+00DE", SIMPLE["upper"]["U+00FE"], "þ upper"
  assert_equal "U+00C0", SIMPLE["upper"]["U+00E0"], "à upper"
  assert_equal "U+00DF", SIMPLE["lower"]["U+1E9E"], "ẞ simple lower"
  assert_equal "U+0069", SIMPLE["lower"]["U+0130"], "İ simple lower"
  assert !SIMPLE["upper"].key?("U+00DF"), "ß has no simple uppercase (the full mapping is SS)"
  assert_equal "U+01C5", SIMPLE["title"]["U+01C5"], "ǅ title self-map"
  assert_equal "U+01C4", SIMPLE["upper"]["U+01C5"], "ǅ simple upper"
  # every map is U+XXXX -> U+XXXX, sorted by code point
  %w[upper lower title].each do |kind|
    map = SIMPLE[kind]
    keys = map.keys
    assert_equal keys, keys.sort_by { |k| cp_int(k) }, "#{kind} keys sorted ascending"
    map.each do |k, v|
      cp_int(k)
      cp_int(v)
    end
  end
end

check("casing.json special entries pin the unconditional and language rows") do
  entry = lambda do |code, language = nil, condition = nil|
    SPECIAL.find { |e| e["code"] == code && e["language"] == language && e["condition"] == condition }
  end
  sharp_s = entry.call("U+00DF")
  assert_equal %w[U+0053 U+0053], sharp_s["upper"], "ß upper"
  assert_equal %w[U+0053 U+0073], sharp_s["title"], "ß title"
  assert_equal %w[U+00DF], sharp_s["lower"], "ß lower"
  assert !sharp_s.key?("language") && !sharp_s.key?("condition"), "ß is unconditional"

  dotted = entry.call("U+0130")
  assert_equal %w[U+0069 U+0307], dotted["lower"], "İ lower"
  assert_equal %w[U+0069], entry.call("U+0130", "tr")["lower"], "İ tr lower"
  assert_equal %w[U+0069], entry.call("U+0130", "az")["lower"], "İ az lower"
  assert_equal %w[U+0131], entry.call("U+0049", "tr", "Not_Before_Dot")["lower"], "tr I lower"
  assert_equal %w[U+0131], entry.call("U+0049", "az", "Not_Before_Dot")["lower"], "az I lower"
  assert_equal %w[U+0069 U+0307], entry.call("U+0049", "lt", "More_Above")["lower"], "lt I More_Above lower"
  assert_equal %w[U+0069 U+0307 U+0300], entry.call("U+00CC", "lt")["lower"], "lt Ì lower"
  assert_equal %w[U+03C2], entry.call("U+03A3", nil, "Final_Sigma")["lower"], "Σ Final_Sigma lower"
  # the Lithuanian After_Soft_Dotted deletion: empty title/upper lists
  deletion = entry.call("U+0307", "lt", "After_Soft_Dotted")
  assert_equal [], deletion["title"], "U+0307 lt title is a deletion"
  assert_equal [], deletion["upper"], "U+0307 lt upper is a deletion"
  # the tr/az After_I deletion of the combining dot's lower mapping
  assert_equal [], entry.call("U+0307", "tr", "After_I")["lower"], "U+0307 tr After_I lower is a deletion"

  # every entry carries exactly the expected keys; the list is sorted
  SPECIAL.each do |e|
    assert e.keys.all? { |k| %w[code language condition lower title upper].include?(k) }, "unexpected key in #{e.inspect}"
    %w[lower title upper].each do |f|
      assert e[f].is_a?(Array), "#{e['code']} #{f} is an array"
      e[f].each { |t| cp_int(t) }
    end
  end
  keys = SPECIAL.map { |e| [cp_int(e["code"]), e["language"].to_s, e["condition"].to_s] }
  assert_equal keys, keys.sort, "special entries sorted by code, language, condition"
end

check("casing.json folding maps pin the full and Turkic entries") do
  default = FOLD["default"]
  assert_equal %w[U+0073 U+0073], default["U+00DF"], "fold ß"
  assert_equal %w[U+0073 U+0073], default["U+1E9E"], "fold ẞ (F entry)"
  assert_equal %w[U+0061], default["U+0041"], "fold A"
  assert_equal %w[U+0069 U+0307], default["U+0130"], "fold İ (default F entry)"
  assert_equal %w[U+03B9 U+0308 U+0301], default["U+0390"], "fold ΐ (F entry)"
  assert_equal({ "U+0049" => %w[U+0131], "U+0130" => %w[U+0069] }, FOLD["turkic"], "Turkic entries")
  # sorted; every target is a U+XXXX scalar
  keys = default.keys
  assert_equal keys, keys.sort_by { |k| cp_int(k) }, "default folding sorted"
  default.each do |k, v|
    cp_int(k)
    assert v.is_a?(Array) && !v.empty?, "#{k} folding is a non-empty array"
    v.each { |t| cp_int(t) }
  end
end

check("the subset builder carries the casing family") do
  Dir.mktmpdir("rhoella-cldr-casing-subset-") do |dir|
    out = File.join(dir, "subset")
    stdout, stderr, status = TestHelper.run_tool(
      "subset_package.rb", "--out", out,
      "--locales", "en", "--families", "casing,plural-rules"
    )
    assert status.success?, "subset build failed: #{stderr}"
    manifest = JSON.parse(File.read(File.join(out, "manifest.json")))
    assert manifest["artifacts"].key?("casing.json"), "casing.json missing from the subset"
    assert_match(/^subset: 2 artifacts/, stdout)
    assert_equal MANIFEST["artifacts"]["casing.json"]["sha256"],
                 manifest["artifacts"]["casing.json"]["sha256"], "seal entry copied verbatim"
    _o, err, st = TestHelper.run_tool("verify_cldr.rb", out)
    assert st.success?, "subset verify failed: #{err}"
  end
end

finish!
