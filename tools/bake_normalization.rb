# frozen_string_literal: true

# The Unicode normalization compatibility bake (rhoella/rhoella#470): the
# Unicode Character Database 18.0.0 data the Ruby reference's worker-Ractor
# NFKC/NFKD (and spec-correct NFC composition) need — sealed into the
# global data/normalization.json.
#
# The artifact carries two tables, both parsed verbatim from the pinned
# UCD 18.0.0 files:
#
#   compatibility_decompositions   every code point whose UnicodeData.txt
#                                  field 5 decomposition carries a tag
#                                  (<font>, <compat>, <super>, <sub>,
#                                  <circle>, <wide>, <narrow>, <small>,
#                                  <vertical>, <square>, <fraction>,
#                                  <noBreak>, <initial>, <medial>,
#                                  <final>, <isolated>) — the RAW one-step
#                                  mapping (the code points after the tag,
#                                  as "U+XXXX" strings). Exactly the code
#                                  points whose full NFKD differs from
#                                  their full NFD. The consumer expands
#                                  recursively: a compatibility target may
#                                  itself be a compatibility entry (69
#                                  in Unicode 18.0.0) or a canonical
#                                  decomposition entry (28), and canonical
#                                  decompositions nest in turn — fold the
#                                  target through this table and the
#                                  reference's baked canonical NFD table
#                                  (Rhoella::Collation::NFD_DECOMPOSITIONS),
#                                  Hangul syllables decompose
#                                  algorithmically, then apply canonical
#                                  ordering from CANONICAL_COMBINING_CLASSES.
#                                  NFKC = NFKD, then canonical composition
#                                  (the reference's derived composition
#                                  pairs) skipping composition_exclusions.
#
#   composition_exclusions         the Full_Composition_Exclusion code
#                                  points from DerivedNormalizationProps.txt
#                                  (the UAX #15 composition exclusions:
#                                  script-specific exclusions + singleton
#                                  decompositions + non-starter
#                                  decompositions) — the code points a
#                                  composition pass must never compose back
#                                  to.
#
# The canonical decomposition table itself is NOT duplicated here: the
# Ruby reference already bakes it as
# Rhoella::Collation::NFD_DECOMPOSITIONS (+ CANONICAL_COMBINING_CLASSES)
# for the worker-Ractor NFD/NFC path (rhoella/rhoella#301).
#
# Counts at UCD 18.0.0 (pinned by test/test_normalization.rb):
#   3,901 compatibility decomposition entries (5,982 code points whose
#   full NFKD differs from the code point itself: 2,081 canonical + 3,901
#   compatibility — the canonical entries are the NFD table's 2,081);
#   1,120 Full_Composition_Exclusion code points.
#
# Sources: the pinned UCD 18.0.0 files below (each sha256-pinned).
# OFFLINE tooling like bake_cldr.rb: CI never re-bakes; it verifies the
# seal.
#
#   ruby tools/bake_normalization.rb
#
# Fetch the UCD files once into the cache (<CLDR_CACHE>/ucd-18.0.0/,
# override with UCD_CACHE):
#
#   curl -sL -o "$CLDR_CACHE/ucd-18.0.0/UnicodeData.txt" \
#     https://www.unicode.org/Public/18.0.0/ucd/UnicodeData.txt
#   curl -sL -o "$CLDR_CACHE/ucd-18.0.0/DerivedNormalizationProps.txt" \
#     https://www.unicode.org/Public/18.0.0/ucd/DerivedNormalizationProps.txt
#
# After EVERY bake: ruby tools/bake_delta.rb [previous-tag] — the
# machine-readable delta vs the previous release; CI fails when the
# committed delta.json is stale.

require "digest"
require "json"
require_relative "cache_dir"

UCD_VERSION = ENV.fetch("UCD_VERSION", "18.0.0")
CLDR_RELEASE = ENV.fetch("CLDR_RELEASE", "49.1.0")
CLDR_CACHE_DIR = RhoellaCache.subdir("cldr", env_var: "CLDR_CACHE", legacy_dir: ".cldr-cache")
UCD_DIR = ENV["UCD_CACHE"].to_s.empty? ? File.join(CLDR_CACHE_DIR, "ucd-#{UCD_VERSION}") : File.expand_path(ENV["UCD_CACHE"])
UCD_BASE_URL = "https://www.unicode.org/Public/#{UCD_VERSION}/ucd"
MAX_CP = 0x10FFFF

# file name => [pinned sha256, byte size, optional header date]
SOURCES = {
  "UnicodeData.txt" => ["0736451de439ae7baf1425136617da495e09ee5afbe6e394374db7009ea08950", 2_243_593, nil],
  "DerivedNormalizationProps.txt" => ["98ac7f67d985fe781e317f6182e885e94cabb0c314769e6dd73e48b226931ccd", 1_396_877, "2026-02-03"],
}.freeze

def ucd_path(name)
  sha, bytes, = SOURCES.fetch(name)
  path = File.join(UCD_DIR, name)
  unless File.file?(path)
    raise "missing #{path} — fetch it once (curl -sL -o #{path} #{UCD_BASE_URL}/#{name}) " \
          "and keep it in the cache; CI never downloads"
  end
  actual = Digest::SHA256.file(path).hexdigest
  unless actual == sha
    raise "unexpected sha256 for #{path}: #{actual} (pinned UCD #{UCD_VERSION} is #{sha}) — " \
          "the source file moved; re-pin deliberately"
  end
  actual_bytes = File.size(path)
  raise "unexpected byte size for #{path}: #{actual_bytes} (pinned #{bytes})" unless actual_bytes == bytes

  path
end

def cp_str(cp)
  format("U+%04X", cp)
end

def parse_cp(token)
  m = /\AU\+([0-9A-F]{4,6})\z/.match(token)
  raise "malformed code point #{token.inspect}" unless m

  cp = m[1].to_i(16)
  raise "code point out of range: #{token}" if cp > MAX_CP || cp.between?(0xD800, 0xDFFF)

  cp
end

# --- UnicodeData.txt: the tagged (compatibility) decomposition field -------

compat = {}
File.foreach(ucd_path("UnicodeData.txt")) do |line|
  fields = line.chomp.split(";", -1)
  next if fields.size < 6

  cp = fields[0].to_i(16)
  dec = fields[5].to_s.strip
  next if dec.empty?
  next unless dec.start_with?("<") # canonical decompositions live in the NFD table

  m = /\A<[^>]+>\s*([0-9A-F ]+)\z/.match(dec)
  raise "malformed compatibility decomposition for #{cp_str(cp)}: #{dec.inspect}" unless m

  seq = m[1].split.map { |h| h.to_i(16) }
  raise "empty compatibility decomposition for #{cp_str(cp)}" if seq.empty?
  raise "compatibility decomposition of #{cp_str(cp)} repeats itself" if seq.include?(cp)

  seq.each do |c|
    raise "compatibility decomposition of #{cp_str(cp)} targets invalid U+#{c.to_s(16)}" if c > MAX_CP || c.between?(0xD800, 0xDFFF)
  end
  raise "duplicate UnicodeData row for #{cp_str(cp)}" if compat.key?(cp)

  compat[cp] = seq
end

# --- DerivedNormalizationProps.txt: Full_Composition_Exclusion -------------

exclusions = []
File.foreach(ucd_path("DerivedNormalizationProps.txt")) do |line|
  line = line.sub(/#.*/, "").strip
  next if line.empty?

  fields = line.split(";").map(&:strip)
  next unless fields[1] == "Full_Composition_Exclusion"

  m = /\A([0-9A-F]+)(?:\.\.([0-9A-F]+))?\z/.match(fields[0])
  raise "malformed Full_Composition_Exclusion range: #{line.inspect}" unless m

  lo = m[1].to_i(16)
  hi = (m[2] || m[1]).to_i(16)
  raise "inverted range in #{line.inspect}" if lo > hi || hi > MAX_CP

  (lo..hi).each { |cp| exclusions << cp }
end

raise "no Full_Composition_Exclusion rows in DerivedNormalizationProps.txt" if exclusions.empty?
raise "duplicate composition exclusions" unless exclusions.uniq.size == exclusions.size

exclusions.sort!

# --- self-checks: acyclic recursion; the diff-set identity -----------------

# Full canonical decomposition from UnicodeData's untagged field 5 (kept
# here only to check that the stored tagged entries are exactly the code
# points whose full NFKD differs from their full NFD).
canonical = {}
File.foreach(ucd_path("UnicodeData.txt")) do |line|
  fields = line.chomp.split(";", -1)
  next if fields.size < 6

  dec = fields[5].to_s.strip
  next if dec.empty? || dec.start_with?("<")

  canonical[fields[0].to_i(16)] = dec.split.map { |h| h.to_i(16) }
end

memo = {}
visiting = {}
expand_canon = lambda do |cp|
  return memo[cp] if memo.key?(cp)

  if cp.between?(0xAC00, 0xD7A3) # Hangul: algorithmic
    idx = cp - 0xAC00
    t = idx % 28
    out = [0x1100 + (idx / 588), 0x1161 + ((idx % 588) / 28)]
    out << (0x11A7 + t) if t.positive?
    return memo[cp] = out
  end
  return memo[cp] = [cp] unless canonical.key?(cp)

  raise "canonical decomposition cycle at #{cp_str(cp)}" if visiting[cp]

  visiting[cp] = true
  out = canonical[cp].flat_map { |c| expand_canon.call(c) }
  visiting.delete(cp)
  memo[cp] = out
end

memo_k = {}
visiting_k = {}
expand_compat = lambda do |cp|
  return memo_k[cp] if memo_k.key?(cp)
  return memo_k[cp] = expand_canon.call(cp) unless compat.key?(cp)

  raise "compatibility decomposition cycle at #{cp_str(cp)}" if visiting_k[cp]

  visiting_k[cp] = true
  out = compat[cp].flat_map { |c| expand_compat.call(c) }
  visiting_k.delete(cp)
  memo_k[cp] = out
end

diffs = compat.keys.sort.select { |cp| expand_compat.call(cp) != expand_canon.call(cp) }
unless diffs == compat.keys.sort
  missing = compat.keys.sort - diffs
  raise "compatibility table mismatch: #{missing.first(5).map { |c| cp_str(c) }.inspect} do not differ under NFKD"
end

# --- payload -----------------------------------------------------------------

decompositions = compat.keys.sort.to_h { |cp| [cp_str(cp), compat[cp].map { |c| cp_str(c) }] }

source_files = SOURCES.to_h do |name, (sha, bytes, date)|
  meta = { "url" => "#{UCD_BASE_URL}/#{name}", "sha256" => sha, "bytes" => bytes }
  meta["date"] = date if date
  [name, meta]
end

payload = {
  "cldr_release" => CLDR_RELEASE,
  "unicode_version" => UCD_VERSION,
  "source" => {
    "base_url" => UCD_BASE_URL,
    "files" => source_files,
  },
  "compatibility_decompositions" => decompositions,
  "composition_exclusions" => exclusions.map { |cp| cp_str(cp) },
}

path = File.expand_path("data/normalization.json", Dir.pwd)
File.write(path, JSON.generate(payload) << "\n")

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
pkg_manifest["artifacts"]["normalization.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked normalization: #{decompositions.size} compatibility decompositions, " \
     "#{exclusions.size} composition exclusions, UCD #{UCD_VERSION}, #{File.size(path)} bytes"
