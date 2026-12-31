# frozen_string_literal: true

# The segmentation rules bake (rhoella/rhoella#442): the CLDR 49
# segmentation rules from the CLDR repository's common/segments/*.xml —
# the ordered rule chain and variable definitions for the four UAX
# #29/#14 break types (GraphemeClusterBreak, WordBreak, SentenceBreak,
# LineBreak) — sealed into the global data/segmentation-rules.json, the
# rule half of the segmentation data. The property half (the Unicode
# break-class and property tables the rules match on) is the sibling
# artifact data/unicode-properties.json (bake_unicode_properties.rb);
# the per-locale sentence-break suppressions and the locale variable /
# rule tables cldr-json projects stay in data/segmentations.json (the
# existing artifact is unchanged — this bake adds the source-ordered
# rules it cannot carry).
#
# The rule text is verbatim from the CLDR XML (trimmed of the XML
# indentation only; XML entities decoded by the parser). Rule order is
# the CLDR source order — rule priority matters, and the cldr-json
# projection sorts rule ids alphabetically, which loses it.
#
# Unicode rule-text overrides (rhoella/rhoella-cldr#177, #179): CLDR
# 49.1's common/segments/root.xml predates the Unicode 18.0.0 UAX #29 /
# UAX #14 rule revisions, so where the final UAX text differs the baked
# chain carries the Unicode rule verbatim and the change is recorded in
# the artifact's `overrides` block (the ruleset, the rule id, the
# Unicode source, the Unicode rule and the original CLDR rule text).
# The CLDR source is re-read on every bake: an override whose target
# rule already carries the Unicode text (a future CLDR release adopting
# the revision) is dropped, and a rule whose text is neither the
# recorded CLDR form nor the Unicode form raises — the bake never
# silently rewrites an unknown rule.
#
#   grapheme 9.3 — UAX #29 revision 48, Unicode 18.0.0, [187-C47]:
#     \p{InCB=Linker} \p{InCB=Extend}* × \p{InCB=Consonant}
#   CLDR 49.1 carries the pre-revision form
#     $LinkingConsonant $ConjunctExtender* $ConjunctLinker $ConjunctExtender* × $LinkingConsonant.
#   line 12.1 — UAX #14 revision 57, Unicode 18.0.0, LB12a
#   [187-C46]: the final rule is `[^SP HY HH] × GL` (no break between
#   BA and GL); CLDR 49.1 carries the pre-revision form
#   `[^ $SP $BA $HY $HH] × $GL` (with BA excluded). Written in the
#   artifact's CLDR variable notation the rule is `[^ $SP $HY $HH] × $GL`.
#   The Line_Break reassignments [187-C45] (U+2012/U+2013 HH→BA, U+00AD
#   BA→HH) are already carried by the UCD 18.0.0 DerivedLineBreak.txt
#   the property bake reads.
#
# Sources: common/segments/root.xml + the locale override files
# (common/segments/*.xml) from the CLDR 49.1 common archive in the
# offline cache (see tools/cldr_common_source.rb). OFFLINE tooling like
# bake_cldr.rb: CI never re-bakes; it verifies the seal.
#
#   ruby tools/bake_segmentation_rules.rb
#
# After EVERY bake: ruby tools/bake_delta.rb [previous-tag] — the
# machine-readable delta vs the previous release; CI fails when the
# committed delta.json is stale.

require "digest"
require "json"
require "moxml"
require_relative "cache_dir"
require_relative "cldr_common_source"

CLDR_RELEASE = ENV.fetch("CLDR_RELEASE", "49.1.0")
UNICODE_VERSION = ENV.fetch("UCD_VERSION", "18.0.0")

# The Unicode 18.0.0 rule revisions the CLDR 49.1 chains predate
# (rhoella/rhoella-cldr#177). Applied after the CLDR parse and recorded
# in the artifact's `overrides` block; see the header for the rules.
UNICODE_RULE_OVERRIDES = [
  {
    "ruleset" => "grapheme",
    "rule_id" => "9.3",
    "source" => "UAX #29 revision 48 (Unicode 18.0.0) GB9c [187-C47]",
    "unicode_rule" => '\p{Indic_Conjunct_Break=Linker} \p{Indic_Conjunct_Break=Extend}* × \p{Indic_Conjunct_Break=Consonant}',
    "cldr_rule" => "$LinkingConsonant $ConjunctExtender* $ConjunctLinker $ConjunctExtender* × $LinkingConsonant",
  },
  {
    "ruleset" => "line",
    "rule_id" => "12.1",
    "source" => "UAX #14 revision 57 (Unicode 18.0.0) LB12a [187-C46] (UAX text [^SP HY HH] × GL)",
    "unicode_rule" => "[^ $SP $HY $HH] × $GL",
    "cldr_rule" => "[^ $SP $BA $HY $HH] × $GL",
  },
].freeze

# CLDR break type => the artifact's ruleset key.
BREAK_TYPES = {
  "GraphemeClusterBreak" => "grapheme",
  "WordBreak" => "word",
  "SentenceBreak" => "sentence",
  "LineBreak" => "line",
}.freeze

def parse_segment_file(xml, label)
  doc = Moxml.new.parse(xml)
  sections = {}
  doc.xpath("//segmentations/segmentation").each do |node|
    type = node["type"]
    kind = BREAK_TYPES[type]
    raise "#{label}: unknown segmentation type #{type.inspect}" unless kind
    raise "#{label}: duplicate #{type} section" if sections.key?(kind)

    variables = node.xpath("./variables/variable").map do |var|
      id = var["id"]
      definition = var.text.to_s.strip
      raise "#{label}: #{type} variable without id" if id.nil? || id.empty?
      raise "#{label}: #{type} variable #{id} has an empty definition" if definition.empty?

      { "id" => id, "definition" => definition }
    end
    rules = node.xpath("./segmentRules/rule").map do |rule|
      id = rule["id"]
      text = rule.text.to_s.strip
      raise "#{label}: #{type} rule without id" if id.nil? || id.empty?
      raise "#{label}: #{type} rule #{id} has an empty body" if text.empty?

      { "id" => id, "rule" => text }
    end
    section = {}
    section["variables"] = variables unless variables.empty?
    section["rules"] = rules unless rules.empty?
    # A locale section may carry only <suppressions> (de/pt/en/... sentence
    # abbreviations) — already in data/segmentations.json; skip it here.
    next if section.empty?

    sections[kind] = section
  end
  sections
end

root = parse_segment_file(CldrCommonSource.read("common/segments/root.xml"), "root.xml")
BREAK_TYPES.each do |type, kind|
  section = root[kind]
  raise "root.xml does not define the #{kind} ruleset" unless section
  raise "root.xml #{kind} ruleset has no rules" unless section["rules"] && !section["rules"].empty?
  raise "root.xml #{kind} ruleset has no variables" unless section["variables"] && !section["variables"].empty?

  root[kind] = { "type" => type, "variables" => section["variables"], "rules" => section["rules"] }
end

locales = {}
CldrCommonSource.glob("common/segments/*.xml").sort.each do |path|
  base = File.basename(path, ".xml")
  next if base == "root"

  # CLDR's underscore file names become BCP 47-style keys matching the
  # segmentations.json locale keys (zh_Hant → zh-Hant, en_US_POSIX →
  # en-US-POSIX).
  locale = base.tr("_", "-")
  sections = parse_segment_file(CldrCommonSource.read(path), path)
  locales[locale] = sections.sort.to_h unless sections.empty?
end
locales = locales.sort.to_h

overrides = []
UNICODE_RULE_OVERRIDES.each do |ov|
  section = root[ov["ruleset"]]
  rule = section && section["rules"].find { |r| r["id"] == ov["rule_id"] }
  raise "#{ov['ruleset']} ruleset has no rule #{ov['rule_id']} to override" unless rule
  # A future CLDR release adopts the revision: nothing left to override.
  next if rule["rule"] == ov["unicode_rule"]

  unless rule["rule"] == ov["cldr_rule"]
    raise "#{ov['ruleset']} rule #{ov['rule_id']} has unexpected text #{rule['rule'].inspect} — " \
          "neither the recorded CLDR form nor the Unicode override"
  end

  rule["rule"] = ov["unicode_rule"]
  overrides << {
    "ruleset" => ov["ruleset"],
    "rule_id" => ov["rule_id"],
    "source" => ov["source"],
    "unicode_rule" => ov["unicode_rule"],
    "cldr_rule" => ov["cldr_rule"],
  }
end

payload = {
  "cldr_release" => CLDR_RELEASE,
  "unicode_version" => UNICODE_VERSION,
  "properties_artifact" => "unicode-properties.json",
  "suppressions_artifact" => "segmentations.json",
  "rulesets" => BREAK_TYPES.values.to_h { |kind| [kind, root[kind]] },
  "locales" => locales,
  "overrides" => overrides,
}

path = File.expand_path("data/segmentation-rules.json", Dir.pwd)
File.write(path, JSON.generate(payload) << "\n")

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
pkg_manifest["artifacts"]["segmentation-rules.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

counts = BREAK_TYPES.values.map do |kind|
  "#{kind} #{root[kind]['variables']&.size || 0}v/#{root[kind]['rules'].size}r"
end.join(", ")
puts "baked segmentation rules: #{counts}; #{locales.size} locale overrides " \
     "(#{locales.keys.join(', ')}); #{overrides.size} Unicode overrides " \
     "(#{overrides.map { |o| "#{o['ruleset']} #{o['rule_id']}" }.join(', ')}); " \
     "CLDR #{CLDR_RELEASE}, UCD #{UNICODE_VERSION}; #{File.size(path)} bytes"
