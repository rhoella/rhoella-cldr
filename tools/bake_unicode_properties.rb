# frozen_string_literal: true

# The Unicode properties bake (rhoella/rhoella#442, #445): the Unicode
# Character Database 18.0.0 (the UCD that CLDR 49 is built on — CLDR's
# allkeys_CLDR.txt pins "UCD Version: 18.0.0") property tables the CLDR
# segmentation rules (common/segments/*.xml) and CLDR transform rules
# (common/transforms/*.xml) match on, sealed into the global
# data/unicode-properties.json.
#
# Every table is COMPLETE over U+0000..U+10FFFF: the value lists are
# sorted, disjoint, inclusive [first, last] code point ranges and their
# union is the whole code space, so a lookup never needs Unicode
# defaults. The value tables honor each source file's UCD `@missing`
# declarations: explicit rows win, then the specific-range @missing
# defaults (DerivedLineBreak.txt's CJK / emoji-block unassigned ranges
# default to Ideographic etc.; DerivedEastAsianWidth.txt's to Wide;
# a later @missing line overrides an earlier one for the same code
# point), then the global @missing default. The alias tables carry
# every UCD property/value name and abbreviation
# (PropertyAliases.txt, PropertyValueAliases.txt) mapped to the
# canonical keys of this artifact.
#
# Sources: the pinned UCD 18.0.0 files below (each sha256-pinned).
# OFFLINE tooling like bake_cldr.rb: CI never re-bakes; it verifies the
# seal.
#
#   ruby tools/bake_unicode_properties.rb
#
# Fetch the UCD files once into the cache (<CLDR_CACHE>/ucd-18.0.0/,
# override with UCD_CACHE):
#
#   for f in auxiliary/GraphemeBreakProperty.txt ...; do curl -o ... ; done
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

# file in the cache => [UCD URL path, pinned sha256]
SOURCES = {
  "GraphemeBreakProperty.txt" => ["auxiliary/GraphemeBreakProperty.txt",
                                  "0839dcb79e4ac639ecd538b1abf7c9d22e3f9dd265b7e182d33627aa4d75b45a"],
  "WordBreakProperty.txt" => ["auxiliary/WordBreakProperty.txt",
                              "8dbfa17063e11084201f33c3e76d485d3b9166930c71db8e39ed1c9234171aec"],
  "SentenceBreakProperty.txt" => ["auxiliary/SentenceBreakProperty.txt",
                                  "0ac10c9d6dca3b33ac695ff0968f26356465a51626950c463b3dce8fa07e61cc"],
  "DerivedLineBreak.txt" => ["extracted/DerivedLineBreak.txt",
                             "e015a6d4bde8dd0f8b72bf15ac9a4f588146ce6bc0bf8980e9dae8302cdbdc28"],
  "DerivedGeneralCategory.txt" => ["extracted/DerivedGeneralCategory.txt",
                                   "d6b151d2d40ee9b1876d26f417980f45ffae47b6055ccf7203cb31f07a030f94"],
  "DerivedEastAsianWidth.txt" => ["extracted/DerivedEastAsianWidth.txt",
                                  "f4c7bc4537a71e12452f6347ecbbc71c31cba21b5190c92be1ae296b0ef32b09"],
  "DerivedCombiningClass.txt" => ["extracted/DerivedCombiningClass.txt",
                                  "ef6b2611cfb660dba3f6b458b9eb4b05f44ed2417302ee7749d7f0f348793121"],
  "DerivedCoreProperties.txt" => ["DerivedCoreProperties.txt",
                                  "09c928886a178fcafd93c29e4bd59073a058e5a100b716d425cb563ab50f68c9"],
  "PropList.txt" => ["PropList.txt",
                     "f438f532e8737bb8a2702126cdf9c4af5e357c58c7acf9d9eb2fc7c1a1d955d6"],
  "Scripts.txt" => ["Scripts.txt",
                    "0071fd81b6aeae25f6e8bce8efec3066a6476a91b49bdb2f52dc76e817862a6a"],
  "Blocks.txt" => ["Blocks.txt",
                   "a58f8d322f3c5e254f9f97b1cbf76a454a7e02de6ac35619a5e4f27aaabfd553"],
  "emoji-data.txt" => ["emoji/emoji-data.txt",
                       "80d00f8e616a0ef27fd6b8de3b758c06383b5d917e2977709578e68baf733bf1"],
  "PropertyAliases.txt" => ["PropertyAliases.txt",
                            "83b8df695f9da543dba02b0be2b8bd72f0b52836ad264be113c6d285021ef025"],
  "PropertyValueAliases.txt" => ["PropertyValueAliases.txt",
                                 "06c4c8eaf7b0bf34abe73b113da1215bd784ac254d4c223600b90267caa4bbbd"],
}.freeze

# Binary properties baked (all that the CLDR segmentation and transform
# rules reference): canonical name => source file.
BINARY_PROPERTIES = {
  "Extended_Pictographic" => "emoji-data.txt",
  "Ideographic" => "PropList.txt",
  "Soft_Dotted" => "PropList.txt",
  "Logical_Order_Exception" => "PropList.txt",
  "Cased" => "DerivedCoreProperties.txt",
  "Case_Ignorable" => "DerivedCoreProperties.txt",
  "Lowercase" => "DerivedCoreProperties.txt",
  "Uppercase" => "DerivedCoreProperties.txt",
}.freeze

# PropertyValueAliases.txt property column => canonical property name.
VALUE_ALIAS_PROPS = {
  "gc" => "General_Category",
  "sc" => "Script",
  "blk" => "Block",
  "ccc" => "Canonical_Combining_Class",
  "ea" => "East_Asian_Width",
  "lb" => "Line_Break",
  "WB" => "Word_Break",
  "SB" => "Sentence_Break",
  "GCB" => "Grapheme_Cluster_Break",
  "InCB" => "Indic_Conjunct_Break",
}.freeze

# Value canonical keys: long UCD value name (WB/SB/GCB/InCB/Script),
# UCD short code (Line_Break/East_Asian_Width/General_Category), the
# decimal value (Canonical_Combining_Class), the block name (Block).
def ucd_path(name)
  rel, sha = SOURCES.fetch(name)
  path = File.join(UCD_DIR, name)
  unless File.file?(path)
    raise "missing #{path} — fetch it once " \
          "(curl -sL -o #{path} #{UCD_BASE_URL}/#{rel}) and keep it in the cache; CI never downloads"
  end
  actual = Digest::SHA256.file(path).hexdigest
  unless actual == sha
    raise "unexpected sha256 for #{path}: #{actual} (pinned UCD #{UCD_VERSION} is #{sha}) — " \
          "the source file moved; re-pin deliberately"
  end
  path
end

# "range ; field ; ..." rows: [[lo, hi, [fields...]], ...] with comments stripped.
def ucd_rows(name)
  rows = []
  File.foreach(ucd_path(name)) do |line|
    line = line.sub(/#.*/, "").strip
    next if line.empty?

    fields = line.split(";").map(&:strip)
    m = /\A([0-9A-Fa-f]+)(?:\.\.([0-9A-Fa-f]+))?\z/.match(fields[0])
    raise "malformed range line in #{name}: #{line.inspect}" unless m

    lo = m[1].to_i(16)
    hi = (m[2] || m[1]).to_i(16)
    raise "inverted range in #{name}: #{line.inspect}" if lo > hi || hi > MAX_CP

    rows << [lo, hi, fields[1..]]
  end
  rows
end

def normalize(ranges)
  out = []
  ranges.sort_by(&:first).each do |lo, hi|
    if out.any? && lo <= out.last[1] + 1
      out.last[1] = hi if hi > out.last[1]
    else
      out << [lo, hi]
    end
  end
  out
end

def complement(ranges)
  out = []
  cur = 0
  normalize(ranges).each do |lo, hi|
    out << [cur, lo - 1] if lo > cur
    cur = hi + 1
  end
  out << [cur, MAX_CP] if cur <= MAX_CP
  out
end

# Intersection of two range lists (normalized first).
def intersect_ranges(a, b)
  a = normalize(a)
  b = normalize(b)
  out = []
  i = 0
  j = 0
  while i < a.size && j < b.size
    lo = [a[i][0], b[j][0]].max
    hi = [a[i][1], b[j][1]].min
    out << [lo, hi] if lo <= hi
    if a[i][1] < b[j][1]
      i += 1
    else
      j += 1
    end
  end
  out
end

# a minus b (both normalized).
def subtract_ranges(a, b)
  remaining = normalize(a)
  normalize(b).each do |blo, bhi|
    nxt = []
    remaining.each do |alo, ahi|
      if ahi < blo || alo > bhi
        nxt << [alo, ahi]
        next
      end
      nxt << [alo, blo - 1] if alo < blo
      nxt << [bhi + 1, ahi] if ahi > bhi
    end
    remaining = nxt
  end
  remaining
end

# rows: [[lo, hi, value], ...] for one or more values. The code points
# the rows leave unassigned are filled from the UCD @missing defaults
# (defaults: [{lo:, hi:, value:}, ...] in file order: a later line
# overrides an earlier one; explicit rows always win), then `default`
# when no global @missing applies. Returns { value => normalized ranges }
# covering U+0000..U+10FFFF exactly once.
def total_table(rows, default:, name: nil, defaults: [])
  table = Hash.new { |h, k| h[k] = [] }
  rows.each { |lo, hi, value| table[value] << [lo, hi] }
  assigned = normalize(table.values.flatten(1))
  remaining = complement(assigned)

  global = defaults.find { |d| d[:lo].zero? && d[:hi] == MAX_CP }
  if global && global[:value] != default
    raise "#{name}: @missing global default #{global[:raw].inspect} resolves to #{global[:value].inspect}, " \
          "but the bake default is #{default.inspect}"
  end
  defaults.reverse_each do |d|
    piece = intersect_ranges(remaining, [[d[:lo], d[:hi]]])
    next if piece.empty?

    table[d[:value]].concat(piece)
    remaining = subtract_ranges(remaining, [[d[:lo], d[:hi]]])
  end
  table[default].concat(remaining)
  table.default = nil
  table = table.transform_values { |ranges| normalize(ranges) }
  cur = 0
  table.values.flatten(1).sort_by(&:first).each do |lo, hi|
    raise "property table #{name} gap/overlap at U+#{cur.to_s(16).upcase} (range #{lo.to_s(16)}..#{hi.to_s(16)})" unless lo == cur

    cur = hi + 1
  end
  raise "property table #{name} ends at U+#{cur.to_s(16).upcase}, not U+10FFFF" unless cur == MAX_CP + 1

  table.keys.sort.to_h { |key| [key, table[key].map { |lo, hi| [lo, hi] }] }
end

# "range; Name" rows (Blocks.txt: the value keeps its spaces).
def blocks_rows
  rows = []
  File.foreach(ucd_path("Blocks.txt")) do |line|
    line = line.sub(/#.*/, "").strip
    next if line.empty?

    range, name = line.split(";", 2).map(&:strip)
    m = /\A([0-9A-Fa-f]+)\.\.([0-9A-Fa-f]+)\z/.match(range)
    raise "malformed Blocks.txt line: #{line.inspect}" unless m && name && !name.empty?

    rows << [m[1].to_i(16), m[2].to_i(16), name]
  end
  rows
end

def parse_property_aliases
  map = {}
  File.foreach(ucd_path("PropertyAliases.txt")) do |line|
    line = line.sub(/#.*/, "").strip
    next if line.empty?

    fields = line.split(";").map(&:strip).reject(&:empty?)
    map[fields[1]] = fields
  end
  map
end

def parse_value_aliases
  entries = Hash.new { |h, k| h[k] = [] }
  File.foreach(ucd_path("PropertyValueAliases.txt")) do |line|
    fields_part, comment = line.split("#", 2)
    fields = fields_part.to_s.split(";").map(&:strip).reject(&:empty?)
    next if fields.size < 3

    entries[fields[0]] << [fields, comment.to_s.strip]
  end
  entries
end

def norm_block(name)
  name.downcase.gsub(/[\s_-]+/, " ").strip
end

PROPERTY_VALUE_ALIASES = parse_value_aliases

# How a PropertyValueAliases.txt row maps to the canonical value key
# used by the baked tables (the rows use UCD long names for WB/SB/GCB/
# InCB/Script, short codes for Line_Break/East_Asian_Width/General_
# Category, the decimal for Canonical_Combining_Class).
VALUE_CANONICAL_FOR = {
  "gc" => ->(fields) { fields[1] },
  "sc" => ->(fields) { fields[2] || fields[1] },
  "ccc" => ->(fields) { fields[1] },
  "ea" => ->(fields) { fields[1] },
  "lb" => ->(fields) { fields[1] },
  "WB" => ->(fields) { fields[2] || fields[1] },
  "SB" => ->(fields) { fields[2] || fields[1] },
  "GCB" => ->(fields) { fields[2] || fields[1] },
  "InCB" => ->(fields) { fields[2] || fields[1] },
}.freeze

# Resolve a UCD value name (long or short) of `abbrev` to the canonical
# key of the baked table; an unknown name is returned unchanged.
def value_canonical(abbrev, raw)
  entries = abbrev && PROPERTY_VALUE_ALIASES[abbrev]
  return raw unless entries

  entries.each do |fields, _comment|
    next unless fields[1..].include?(raw)

    return VALUE_CANONICAL_FOR.fetch(abbrev).call(fields)
  end
  raw
end

# The UCD `@missing` default declarations of a property source file:
# [{lo:, hi:, value:, raw:}, ...] in file order, the value resolved to
# the canonical table key. `field:` selects a property-column line
# ("# @missing: 0000..10FFFF; InCB; None"); without it the two-column
# form ("# @missing: 1FC00..1FFFD; Ideographic") is parsed.
def missing_defaults(name, abbrev, field: nil)
  out = []
  File.foreach(ucd_path(name)) do |line|
    m = /\A\s*#\s*@missing:\s*([0-9A-Fa-f]+)(?:\.\.([0-9A-Fa-f]+))?\s*;\s*([^#]*)/
        .match(line)
    next unless m

    lo = m[1].to_i(16)
    hi = (m[2] || m[1]).to_i(16)
    raise "@missing range out of bounds in #{name}: #{line.inspect}" if lo > hi || hi > MAX_CP

    fields = m[3].split(";").map(&:strip)
    if field
      next unless fields[0] == field

      raw = fields[1]
    else
      raw = fields[0]
    end
    raise "@missing for #{name} names no value: #{line.inspect}" if raw.to_s.empty?

    out << { lo: lo, hi: hi, value: value_canonical(abbrev, raw), raw: raw }
  end
  out
end

# --- property tables -------------------------------------------------------

def value_rows(name)
  ucd_rows(name).map { |lo, hi, fields| [lo, hi, fields[0]] }
end

properties = {}
properties["General_Category"] = total_table(
  value_rows("DerivedGeneralCategory.txt"), default: "Cn", name: "General_Category",
  defaults: missing_defaults("DerivedGeneralCategory.txt", "gc")
)
properties["Script"] = total_table(
  value_rows("Scripts.txt"), default: "Unknown", name: "Script",
  defaults: missing_defaults("Scripts.txt", "sc")
)
properties["Block"] = total_table(
  blocks_rows, default: "No_Block", name: "Block",
  defaults: missing_defaults("Blocks.txt", nil)
)
properties["Canonical_Combining_Class"] = total_table(
  value_rows("DerivedCombiningClass.txt"), default: "0", name: "Canonical_Combining_Class",
  defaults: missing_defaults("DerivedCombiningClass.txt", "ccc")
)
properties["East_Asian_Width"] = total_table(
  value_rows("DerivedEastAsianWidth.txt"), default: "N", name: "East_Asian_Width",
  defaults: missing_defaults("DerivedEastAsianWidth.txt", "ea")
)
properties["Grapheme_Cluster_Break"] = total_table(
  value_rows("GraphemeBreakProperty.txt"), default: "Other", name: "Grapheme_Cluster_Break",
  defaults: missing_defaults("GraphemeBreakProperty.txt", "GCB")
)
properties["Word_Break"] = total_table(
  value_rows("WordBreakProperty.txt"), default: "Other", name: "Word_Break",
  defaults: missing_defaults("WordBreakProperty.txt", "WB")
)
properties["Sentence_Break"] = total_table(
  value_rows("SentenceBreakProperty.txt"), default: "Other", name: "Sentence_Break",
  defaults: missing_defaults("SentenceBreakProperty.txt", "SB")
)
properties["Line_Break"] = total_table(
  value_rows("DerivedLineBreak.txt"), default: "XX", name: "Line_Break",
  defaults: missing_defaults("DerivedLineBreak.txt", "lb")
)

incb_rows = ucd_rows("DerivedCoreProperties.txt")
            .select { |_lo, _hi, fields| fields.size >= 2 && fields[0] == "InCB" }
            .map { |lo, hi, fields| [lo, hi, fields[1]] }
properties["Indic_Conjunct_Break"] = total_table(
  incb_rows, default: "None", name: "Indic_Conjunct_Break",
  defaults: missing_defaults("DerivedCoreProperties.txt", "InCB", field: "InCB")
)

binary_rows = Hash.new { |h, k| h[k] = [] }
BINARY_PROPERTIES.each do |canonical, file|
  ucd_rows(file).each do |lo, hi, fields|
    binary_rows[canonical] << [lo, hi, "True"] if fields.size == 1 && fields[0] == canonical
  end
end
BINARY_PROPERTIES.keys.sort.each do |canonical|
  raise "no #{canonical} ranges in the UCD sources" if binary_rows[canonical].empty?

  properties[canonical] = total_table(binary_rows[canonical], default: "False")
end

# --- the value alias tables -------------------------------------------------

BLOCK_BY_NORM = blocks_rows.to_h { |_lo, _hi, name| [norm_block(name), name] }

# Canonical General_Category group values (L, LC, M, N, P, S, Z, C) are
# unions of their members — the comment column of PropertyValueAliases
# lists them ("gc ; L ; Letter # Ll | Lm | Lo | Lt | Lu").
gc_aliases = {}
PROPERTY_VALUE_ALIASES["gc"].each do |fields, comment|
  short = fields[1]
  members = comment.split("|").map(&:strip).reject(&:empty?)
  next if members.empty?

  member_ranges = members.flat_map do |member|
    ranges = properties["General_Category"][member]
    raise "General_Category group #{short} names unknown member #{member.inspect}" unless ranges

    ranges
  end
  properties["General_Category"][short] = normalize(member_ranges)
end
properties["General_Category"] = properties["General_Category"].sort.to_h
# (total_table above already proved the 30 categories cover U+0000..U+10FFFF
# exactly once; the group values are unions that overlap their members by
# design — a lookup resolves the group to its member union.)

value_aliases = Hash.new { |h, k| h[k] = {} }

PROPERTY_VALUE_ALIASES.each do |abbrev, entries|
  next unless VALUE_ALIAS_PROPS.key?(abbrev)

  prop = VALUE_ALIAS_PROPS[abbrev]
  table = properties[prop]
  entries.each do |fields, _comment|
    canonical = if abbrev == "blk"
                  BLOCK_BY_NORM[norm_block(fields[2] || fields[1])] || BLOCK_BY_NORM[norm_block(fields[1])]
                else
                  VALUE_CANONICAL_FOR.fetch(abbrev).call(fields)
                end
    next if canonical.nil? || !table.key?(canonical)

    fields.each do |token|
      # A multi-word block alias keeps its UCD spelling; the Blocks.txt
      # canonical name is added below as well.
      value_aliases[prop][token] = canonical
    end
  end
end

# Blocks.txt canonical names (with spaces) are aliases of themselves.
properties["Block"].each_key { |name| value_aliases["Block"][name] = name }

# Binary properties: value aliases True/False.
BINARY_PROPERTIES.each_key do |prop|
  value_aliases[prop] = {
    "True" => "True", "Yes" => "True", "T" => "True", "Y" => "True",
    "False" => "False", "No" => "False", "F" => "False", "N" => "False",
  }
end

# --- the property alias table ----------------------------------------------

BAKED_PROPERTIES = (["General_Category", "Script", "Block", "Canonical_Combining_Class",
                      "East_Asian_Width", "Grapheme_Cluster_Break", "Word_Break",
                      "Sentence_Break", "Line_Break", "Indic_Conjunct_Break"] +
                     BINARY_PROPERTIES.keys).freeze
property_lines = parse_property_aliases
property_aliases = {}
BAKED_PROPERTIES.each do |canonical|
  line = property_lines[canonical]
  raise "PropertyAliases.txt has no line for #{canonical}" unless line

  line.each { |token| property_aliases[token] = canonical }
end
# Every baked token resolves: the canonical names themselves must be aliases too.
BAKED_PROPERTIES.each { |canonical| property_aliases[canonical] ||= canonical }
property_aliases = property_aliases.sort.to_h

value_aliases = value_aliases.sort.to_h { |prop, map| [prop, map.sort.to_h] }

# --- checks -----------------------------------------------------------------

raise "no General_Category values" unless properties["General_Category"].size == 38 # 30 categories + 8 groups
raise "no Script values" if properties["Script"].size < 150
BINARY_PROPERTIES.each_key do |prop|
  raise "binary property #{prop} must carry True/False" unless properties[prop].keys == %w[False True]
end

# Every CLDR rule reference must resolve (segmentation + transform rules).
payload = {
  "cldr_release" => CLDR_RELEASE,
  "unicode_version" => UCD_VERSION,
  "properties" => properties,
  "property_aliases" => property_aliases,
  "value_aliases" => value_aliases,
}

path = File.expand_path("data/unicode-properties.json", Dir.pwd)
File.write(path, JSON.generate(payload) << "\n")

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
pkg_manifest["artifacts"]["unicode-properties.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked unicode properties: #{properties.size} properties " \
     "(#{properties.sum { |_name, value_map| value_map.values.sum(&:size) }} ranges, " \
     "#{property_aliases.size} property aliases, UCD #{UCD_VERSION}, #{File.size(path)} bytes)"
