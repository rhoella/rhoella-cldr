# frozen_string_literal: true

# The Unicode casing bake (rhoella/rhoella/#495, rhoella/rhoella-cldr#190):
# the full Unicode Character Database 18.0.0 case-mapping data the Ruby
# reference's `case_map` and the Rust/TS/Python ports consume — sealed
# into the global data/casing.json.
#
# The artifact carries the three layers of the UCD 18.0.0 case data:
#
#   simple    the simple one-to-one mappings from UnicodeData.txt fields
#             12 (uppercase), 13 (lowercase) and 14 (titlecase): each a
#             code point -> code point map (only code points whose field
#             is non-empty — the rest map to themselves; the 50 title
#             entries that map to themselves — the titlecase digraph
#             letters — are carried verbatim). Code points with an
#             unconditional SpecialCasing entry override the simple
#             mapping for the full mapping.
#
#   special   every SpecialCasing.txt entry: the unconditional ones (104
#             in Unicode 18.0.0) and the conditional/language ones (16:
#             Final_Sigma for U+03A3, After_Soft_Dotted / More_Above /
#             After_I / Not_Before_Dot for the lt / tr / az languages).
#             Each entry stores the lower / title / upper mappings as
#             U+XXXX lists (an EMPTY list is a deletion — e.g. the
#             Lithuanian After_Soft_Dotted U+0307 title/upper mappings)
#             and, when present, the `language` (lt / tr / az) and
#             `condition` (Final_Sigma, After_Soft_Dotted, More_Above,
#             Before_Dot, After_I, Not_Before_Dot) fields verbatim.
#
#   folding   the full case folding. `default` = CaseFolding.txt statuses
#             C (common) and F (full) — 1,606 code points; `turkic` = the
#             status T entries (U+0049 -> U+0131, U+0130 -> U+0069) for
#             the tr / az languages. The status S (simple) entries are
#             not carried: the full map already covers those code
#             points. A consumer applying Turkic folding takes the
#             `turkic` mapping when the code point has one and the
#             `default` mapping otherwise.
#
# Counts at UCD 18.0.0 (pinned by test/test_casing.rb):
#   1,525 simple uppercase, 1,508 simple lowercase, 1,529 simple
#   titlecase mappings; 120 SpecialCasing entries (104 unconditional,
#   16 conditional/language: lt 7, tr 4, az 4 — Final_Sigma 1,
#   After_Soft_Dotted 1, More_Above 3, After_I 2, Not_Before_Dot 2);
#   1,606 default folding entries (C 1,501 + F 105), 2 Turkic entries.
#
# Sources: the pinned UCD 18.0.0 files below (each sha256-pinned).
# OFFLINE tooling like bake_cldr.rb: CI never re-bakes; it verifies the
# seal.
#
#   ruby tools/bake_casing.rb
#
# Fetch the UCD files once into the cache (<CLDR_CACHE>/ucd-18.0.0/,
# override with UCD_CACHE):
#
#   curl -sL -o "$CLDR_CACHE/ucd-18.0.0/UnicodeData.txt" \
#     https://www.unicode.org/Public/18.0.0/ucd/UnicodeData.txt
#   curl -sL -o "$CLDR_CACHE/ucd-18.0.0/SpecialCasing.txt" \
#     https://www.unicode.org/Public/18.0.0/ucd/SpecialCasing.txt
#   curl -sL -o "$CLDR_CACHE/ucd-18.0.0/CaseFolding.txt" \
#     https://www.unicode.org/Public/18.0.0/ucd/CaseFolding.txt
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
  "SpecialCasing.txt" => ["8538dea57c184f1ef3783885ea79677b10f6efa06423717157e63712f14d1ad2", 17_422, "2026-05-19"],
  "CaseFolding.txt" => ["a004797658a457bec4dc11683e39f69249ea3b595b752dbea6721c4c9f587b0d", 88_776, "2026-02-03"],
}.freeze

LANGUAGES = %w[lt tr az].freeze
CONDITIONS = %w[Final_Sigma After_Soft_Dotted More_Above Before_Dot After_I Not_Before_Dot].freeze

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

def cp_int(token)
  raise "malformed code point #{token.inspect}" unless token.is_a?(String) && token.match?(/\A[0-9A-F]{4,6}\z/)

  cp = token.to_i(16)
  raise "code point out of range: #{token}" if cp > MAX_CP || cp.between?(0xD800, 0xDFFF)

  cp
end

def cp_str(cp)
  format("U+%04X", cp)
end

def parse_mapping(field)
  field.to_s.strip.split.map { |tok| cp_int(tok) }
end

# --- UnicodeData.txt: simple mappings (fields 12, 13, 14) -----------------

simple = { "upper" => {}, "lower" => {}, "title" => {} }
File.foreach(ucd_path("UnicodeData.txt")) do |line|
  fields = line.chomp.split(";", -1)
  next if fields.size < 15

  cp = fields[0].to_i(16)
  [[12, "upper"], [13, "lower"], [14, "title"]].each do |idx, kind|
    token = fields[idx].to_s.strip
    next if token.empty?

    target = cp_int(token)
    # UnicodeData field 14 records 50 code points whose titlecase mapping
    # is themselves (the titlecase digraph letters, e.g. U+01C5) — carried
    # verbatim like the rest of the field.
    if target == cp && kind != "title"
      raise "simple #{kind} mapping of #{cp_str(cp)} maps to itself"
    end
    raise "duplicate simple #{kind} mapping for #{cp_str(cp)}" if simple[kind].key?(cp_str(cp))

    simple[kind][cp_str(cp)] = cp_str(target)
  end
end

# --- SpecialCasing.txt: unconditional + conditional/language entries ------

special = []
seen_special = {}
File.foreach(ucd_path("SpecialCasing.txt")) do |line|
  text = line.sub(/#.*/, "").strip
  next if text.empty?

  fields = text.split(";", -1).map(&:strip)
  fields.pop while fields.size > 5 && fields.last.empty?
  raise "malformed SpecialCasing row: #{line.inspect}" unless fields.size == 5

  code = cp_int(fields[0])
  lower = parse_mapping(fields[1])
  title = parse_mapping(fields[2])
  upper = parse_mapping(fields[3])

  tokens = fields[4].split
  language = nil
  condition = nil
  case tokens.size
  when 0
    nil
  when 1
    if CONDITIONS.include?(tokens[0]) then condition = tokens[0]
    elsif LANGUAGES.include?(tokens[0]) then language = tokens[0]
    else raise "unknown SpecialCasing condition token #{tokens[0].inspect} in #{line.inspect}"
    end
  when 2
    language, condition = tokens
    unless LANGUAGES.include?(language) && CONDITIONS.include?(condition)
      raise "unexpected SpecialCasing language/condition #{tokens.inspect} in #{line.inspect}"
    end
  else
    raise "unexpected SpecialCasing condition #{tokens.inspect} in #{line.inspect}"
  end

  key = [cp_str(code), language, condition]
  raise "duplicate SpecialCasing entry for #{key.inspect}" if seen_special.key?(key)

  seen_special[key] = true
  record = { "code" => cp_str(code) }
  record["language"] = language if language
  record["condition"] = condition if condition
  record["lower"] = lower.map { |c| cp_str(c) }
  record["title"] = title.map { |c| cp_str(c) }
  record["upper"] = upper.map { |c| cp_str(c) }
  special << record
end

special.sort_by! { |r| [r["code"].delete_prefix("U+").to_i(16), r["language"].to_s, r["condition"].to_s] }

# --- CaseFolding.txt: full folding (C + F) and Turkic (T) -----------------

fold_default = {}
fold_turkic = {}
File.foreach(ucd_path("CaseFolding.txt")) do |line|
  text = line.sub(/#.*/, "").strip
  next if text.empty?

  fields = text.split(";", -1).map(&:strip)
  raise "malformed CaseFolding row: #{line.inspect}" if fields.size < 3

  cp = cp_int(fields[0])
  status = fields[1]
  mapping = parse_mapping(fields[2])
  raise "empty CaseFolding mapping for #{cp_str(cp)}" if mapping.empty?

  case status
  when "C", "F"
    raise "duplicate default folding for #{cp_str(cp)}" if fold_default.key?(cp_str(cp))

    fold_default[cp_str(cp)] = mapping.map { |c| cp_str(c) }
  when "T"
    raise "duplicate Turkic folding for #{cp_str(cp)}" if fold_turkic.key?(cp_str(cp))

    fold_turkic[cp_str(cp)] = mapping.map { |c| cp_str(c) }
  when "S"
    next # simple folding: the full map above already covers the code point
  else
    raise "unknown CaseFolding status #{status.inspect} in #{line.inspect}"
  end
end

raise "useless S-less CaseFolding table" if fold_default.empty?

# --- self-checks ------------------------------------------------------------

SIMPLE_COUNTS = { "upper" => 1525, "lower" => 1508, "title" => 1529 }.freeze
SIMPLE_COUNTS.each do |kind, expected|
  got = simple[kind].size
  raise "simple #{kind} mapping count #{got} != pinned #{expected}" unless got == expected
end
raise "special casing entries #{special.size} != pinned 120" unless special.size == 120
raise "unconditional special entries #{special.count { |r| !r.key?("language") && !r.key?("condition") }} != pinned 104" unless
  special.count { |r| !r.key?("language") && !r.key?("condition") } == 104
raise "default folding entries #{fold_default.size} != pinned 1606" unless fold_default.size == 1606
raise "Turkic folding entries #{fold_turkic.size} != pinned 2" unless fold_turkic.size == 2

# spot pins: the shapes the reference tests rely on
{
  ["U+00DF", nil, nil] => { "upper" => %w[U+0053 U+0053], "title" => %w[U+0053 U+0073], "lower" => %w[U+00DF] },
  ["U+0130", "tr", nil] => { "lower" => %w[U+0069] },
  ["U+0130", nil, nil] => { "lower" => %w[U+0069 U+0307] },
  ["U+03A3", nil, "Final_Sigma"] => { "lower" => %w[U+03C2] },
  ["U+0307", "lt", "After_Soft_Dotted"] => { "title" => [], "upper" => [] },
  ["U+0049", "tr", "Not_Before_Dot"] => { "lower" => %w[U+0131] },
}.each do |(code, language, condition), expect|
  entry = special.find { |r| r["code"] == code && r["language"] == language && r["condition"] == condition }
  raise "missing SpecialCasing entry #{[code, language, condition].inspect}" unless entry

  expect.each do |field, value|
    raise "SpecialCasing #{code} #{field}: #{entry[field].inspect} != #{value.inspect}" unless entry[field] == value
  end
end
raise "fold U+00DF != ss" unless fold_default["U+00DF"] == %w[U+0073 U+0073]
raise "simple lower U+0041 != a" unless simple["lower"]["U+0041"] == "U+0061"
raise "simple upper U+00E0 != U+00C0" unless simple["upper"]["U+00E0"] == "U+00C0"
raise "Turkic fold U+0049 != U+0131" unless fold_turkic["U+0049"] == %w[U+0131]
raise "Turkic fold U+0130 != U+0069" unless fold_turkic["U+0130"] == %w[U+0069]

# every mapping target is a valid scalar, and simple maps stay one-to-one
[simple["upper"], simple["lower"], simple["title"]].each do |map|
  map.each_value { |v| cp_int(v.delete_prefix("U+")) }
end
special.each do |r|
  %w[lower title upper].each { |f| r[f].each { |t| cp_int(t.delete_prefix("U+")) } }
end
fold_default.each_value { |seq| seq.each { |t| cp_int(t.delete_prefix("U+")) } }
fold_turkic.each_value { |seq| seq.each { |t| cp_int(t.delete_prefix("U+")) } }

# --- payload ----------------------------------------------------------------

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
  "simple" => simple,
  "special" => special,
  "folding" => {
    "default" => fold_default,
    "turkic" => fold_turkic,
  },
}

path = File.expand_path("data/casing.json", Dir.pwd)
File.write(path, JSON.generate(payload) << "\n")

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
pkg_manifest["artifacts"]["casing.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked casing: #{simple['upper'].size}/#{simple['lower'].size}/#{simple['title'].size} simple " \
     "upper/lower/title mappings, #{special.size} special entries, #{fold_default.size} default + " \
     "#{fold_turkic.size} Turkic folding entries, UCD #{UCD_VERSION}, #{File.size(path)} bytes"
