# frozen_string_literal: true

# The Unicode normalization compatibility bake tests (rhoella/rhoella#470,
# rhoella-cldr#189): data/normalization.json — the UCD 18.0.0 compatibility
# decompositions (UnicodeData.txt field 5 tagged mappings, raw one-step: every
# code point whose full NFKD differs from its full NFD) and the
# Full_Composition_Exclusion list (DerivedNormalizationProps.txt) the Ruby
# reference's worker-Ractor NFKC/NFKD consumes.
#
# Pins: the manifest seal and provenance, the exact counts (3,901
# compatibility decompositions, 1,120 composition exclusions), spot values
# across the tag families (font/compat/super/sub/circle/wide/narrow/small/
# square/fraction/noBreak/vertical/initial-medial-final-isolated), the
# recursive-expansion shape (a compatibility target may itself be a
# compatibility entry or a canonical decomposition entry), Hangul untouched
# (algorithmic, never listed), the composition-exclusion membership rules,
# acyclicity, and the subset builder carrying the singleton family.
#
#   ruby test/test_normalization.rb

require_relative "test_helper"
require "json"
require "set"
require "tmpdir"

REPO = TestHelper::REPO_ROOT
DATA = File.join(REPO, "data")
MANIFEST = JSON.parse(File.read(File.join(DATA, "manifest.json")))

def artifact(name)
  JSON.parse(File.read(File.join(DATA, name)))
end

NORM = artifact("normalization.json")
COMPAT = NORM["compatibility_decompositions"]
EXCL = NORM["composition_exclusions"]

def cp_int(token)
  m = /\AU\+([0-9A-F]{4,6})\z/.match(token)
  raise "malformed code point #{token.inspect}" unless m

  m[1].to_i(16)
end

def cp_str(cp)
  format("U+%04X", cp)
end

# Full NFKD expansion from the raw table: a compatibility target may itself
# be a compatibility entry or a leaf. The reference's baked canonical NFD
# table (Rhoella::Collation::NFD_DECOMPOSITIONS) supplies the canonical
# decompositions; the test carries a two-entry sample for the pinned
# canonical-target cases (U+017D Ž, U+030C the caron is a leaf) so the test
# stays self-contained (CI has no sibling rhoella checkout).
NFD_SAMPLE = { 0x17D => [0x5A, 0x30C] }.freeze

def full_expand(cp, compat, nfd = {}, visiting = Set.new)
  key = cp_str(cp)
  if compat.key?(key)
    raise "compatibility cycle through #{key}" if visiting.include?(key)

    visiting.add(key)
    out = compat[key].flat_map { |t| full_expand(cp_int(t), compat, nfd, visiting) }
    visiting.delete(key)
    return out
  end
  if cp.between?(0xAC00, 0xD7A3)
    idx = cp - 0xAC00
    t = idx % 28
    out = [0x1100 + (idx / 588), 0x1161 + ((idx % 588) / 28)]
    out << (0x11A7 + t) if t.positive?
    return out
  end
  return nfd[cp] if nfd.key?(cp)

  [cp]
end

check("normalization.json is sealed in the manifest and carries provenance") do
  assert MANIFEST["artifacts"].key?("normalization.json"), "normalization.json is not sealed"
  assert_equal MANIFEST["cldr_release"], NORM["cldr_release"], "cldr_release"
  assert_equal "18.0.0", NORM["unicode_version"]
  files = NORM["source"]["files"]
  assert_equal %w[DerivedNormalizationProps.txt UnicodeData.txt], files.keys.sort
  assert_equal "0736451de439ae7baf1425136617da495e09ee5afbe6e394374db7009ea08950",
               files["UnicodeData.txt"]["sha256"]
  assert_equal 2_243_593, files["UnicodeData.txt"]["bytes"]
  assert_equal "98ac7f67d985fe781e317f6182e885e94cabb0c314769e6dd73e48b226931ccd",
               files["DerivedNormalizationProps.txt"]["sha256"]
  assert_equal 1_396_877, files["DerivedNormalizationProps.txt"]["bytes"]
  files.each_value do |meta|
    assert_match(%r{\Ahttps://www\.unicode\.org/Public/18\.0\.0/ucd/}, meta["url"])
  end
end

check("normalization.json carries the UCD 18.0.0 counts") do
  assert_equal 3901, COMPAT.size, "compatibility decomposition entries"
  assert_equal 1120, EXCL.size, "Full_Composition_Exclusion code points"
  # key/value shapes: "U+XXXX" tokens, non-empty mappings, sorted keys
  keys = COMPAT.keys
  assert_equal keys, keys.sort_by { |k| cp_int(k) }, "keys sorted ascending"
  keys.each do |key|
    seq = COMPAT[key]
    assert seq.is_a?(Array) && !seq.empty?, "#{key} empty mapping"
    seq.each { |t| cp_int(t) }
    assert !seq.include?(key), "#{key} decomposes to itself"
  end
  assert_equal EXCL, EXCL.sort_by { |k| cp_int(k) }, "exclusions sorted ascending"
  assert_equal EXCL.uniq, EXCL, "exclusions unique"
end

check("normalization.json pins the compatibility decompositions across the tag families") do
  expected = {
    "U+00A0" => %w[U+0020],                                  # <noBreak> NO-BREAK SPACE
    "U+00A8" => %w[U+0020 U+0308],                           # <compat> DIAERESIS (singleton tag)
    "U+00B2" => %w[U+0032],                                  # <super> SUPERSCRIPT TWO
    "U+00B5" => %w[U+03BC],                                  # <compat> MICRO SIGN
    "U+0132" => %w[U+0049 U+004A],                           # <compat> IJ
    "U+01C4" => %w[U+0044 U+017D],                           # <compat> DZ with caron (canonical target)
    "U+0F77" => %w[U+0FB2 U+0F81],                           # <compat> Tibetan
    "U+2100" => %w[U+0061 U+002F U+0063],                    # <compat> a/c
    "U+2160" => %w[U+0049],                                  # <compat> ROMAN NUMERAL ONE
    "U+2460" => %w[U+0031],                                  # <circle> CIRCLED DIGIT ONE
    "U+337B" => %w[U+5E73 U+6210],                           # <square> ERA NAME HEISEI
    "U+3378" => %w[U+0064 U+006D U+00B2],                    # <square> dm squared (nested compat U+00B2)
    "U+33C2" => %w[U+0061 U+002E U+006D U+002E],             # <square> a.m.
    "U+FB01" => %w[U+0066 U+0069],                           # <compat> fi ligature
    "U+FB03" => %w[U+0066 U+0066 U+0069],                    # <compat> ffi ligature
    "U+FF21" => %w[U+0041],                                  # <wide> FULLWIDTH LATIN CAPITAL A
    "U+FF9E" => %w[U+3099],                                  # <narrow> HALFWIDTH KATAKANA VOICED SOUND MARK
    "U+1D400" => %w[U+0041],                                 # <font> MATHEMATICAL BOLD CAPITAL A
    "U+FDFA" => %w[U+0635 U+0644 U+0649 U+0020 U+0627 U+0644 U+0644 U+0647 U+0020
                   U+0639 U+0644 U+064A U+0647 U+0020 U+0648 U+0633 U+0644 U+0645], # <isolated> ARABIC LIGATURE
  }
  expected.each do |key, seq|
    assert_equal seq, COMPAT[key], "compatibility decomposition of #{key}"
  end
  # Hangul syllables decompose algorithmically — never listed
  assert !COMPAT.key?("U+AC00"), "Hangul syllable must not be a compatibility entry"
  assert !COMPAT.key?("U+D7A3"), "Hangul syllable must not be a compatibility entry"
  # canonical decompositions (untagged field 5) are the NFD table's, not this artifact's
  assert !COMPAT.key?("U+00C0"), "À is canonical, not compatibility"
  assert !COMPAT.key?("U+212B"), "ANGSTROM SIGN is canonical (singleton), not compatibility"
  assert !COMPAT.key?("U+0041"), "ASCII letters have no decomposition"
end

check("normalization.json expands recursively with the canonical NFD table") do
  # U+3378 → d m ² → d m 2 (nested compatibility entry U+00B2)
  assert_equal [0x64, 0x6D, 0x32], full_expand(0x3378, COMPAT), "U+3378 NFKD"
  # U+FB03 → f f i
  assert_equal [0x66, 0x66, 0x69], full_expand(0xFB03, COMPAT), "U+FB03 NFKD"
  # U+FF21 → A
  assert_equal [0x41], full_expand(0xFF21, COMPAT), "U+FF21 NFKD"
  # Hangul syllable through the algorithmic path (U+AC00 → 가)
  assert_equal [0x1100, 0x1161], full_expand(0xAC00, COMPAT), "U+AC00 NFKD"
  # A compatibility target that is a canonical decomposition entry (U+01C4 →
  # D Ž): the consumer folds the target through the canonical NFD table.
  assert_equal [0x44, 0x5A, 0x30C], full_expand(0x1C4, COMPAT, NFD_SAMPLE), "U+01C4 NFKD via NFD"
  assert_equal [0x44, 0x17D], full_expand(0x1C4, COMPAT), "U+01C4 raw compat step"
  # every entry expands to a fixed point without a compatibility cycle
  COMPAT.each_key do |key|
    out = full_expand(cp_int(key), COMPAT, {})
    assert out.all? { |cp| !COMPAT.key?(cp_str(cp)) }, "#{key} did not reach a compatibility fixed point"
  end
end

check("normalization.json composition exclusions follow UAX #15") do
  # script-specific exclusions
  %w[U+0958 U+0959 U+095A U+095B U+095C U+095D U+095E U+095F U+09DC U+1F71 U+FB1D].each do |key|
    assert EXCL.include?(key), "#{key} must be a composition exclusion"
  end
  # singleton decompositions are excluded from composition
  %w[U+0340 U+0341 U+0343 U+0344 U+0374 U+037E U+2126 U+212B].each do |key|
    assert EXCL.include?(key), "#{key} (singleton decomposition) must be a composition exclusion"
  end
  # ordinary composites stay composable
  %w[U+00C0 U+00C5 U+00E9 U+1E14].each do |key|
    assert !EXCL.include?(key), "#{key} must not be a composition exclusion"
  end
  # compatibility-only entries are not canonical composites
  assert !EXCL.include?("U+FB01"), "U+FB01 has no canonical composition"
  assert !EXCL.include?("U+FF21"), "U+FF21 has no canonical composition"
  # every exclusion is a valid scalar
  EXCL.each { |t| cp_int(t) }
end

check("the subset builder carries the normalization family") do
  Dir.mktmpdir("rhoella-cldr-norm-subset-") do |dir|
    out = File.join(dir, "subset")
    stdout, stderr, status = TestHelper.run_tool(
      "subset_package.rb", "--out", out,
      "--locales", "en", "--families", "normalization,plural-rules"
    )
    assert status.success?, "subset build failed: #{stderr}"
    manifest = JSON.parse(File.read(File.join(out, "manifest.json")))
    assert manifest["artifacts"].key?("normalization.json"), "normalization.json missing from the subset"
    assert_match(/^subset: 2 artifacts/, stdout)
    assert_equal MANIFEST["artifacts"]["normalization.json"]["sha256"],
                 manifest["artifacts"]["normalization.json"]["sha256"], "seal entry copied verbatim"
    _o, err, st = TestHelper.run_tool("verify_cldr.rb", out)
    assert st.success?, "subset verify failed: #{err}"
  end
end

finish!
