# frozen_string_literal: true

# The transforms bake (rhoella/rhoella#445): the CLDR 49 transform rules
# from the CLDR repository's common/transforms/*.xml — every transform's
# metadata (source/target script or language, direction, variant,
# visibility, draft status, alias and backward-alias identifiers) and
# its tRule text VERBATIM (the CLDR transform rule syntax is NOT parsed
# here: every leg's engine interprets the same rule text with the
# sibling artifact data/unicode-properties.json) — sealed into the
# global data/transforms.json.
#
# Scope: ALL 380 CLDR 49 transforms ship (external + internal
# visibility, the draft contributed/provisional transforms included and
# flagged by their `draft` field). The `aliases` index maps every alias
# token (CLDR transform ids like "Cyrillic-Latin" and the BCP 47-style
# "und-Latn-t-und-cyrl") and every backwardAlias token to the transform
# and the direction it names: a "forward" alias runs the rule text as
# written; a "backward" alias runs the inverse of the rules (UTS #35:
# the backward transform reverses the rules' direction).
#
# Sources: common/transforms/*.xml from the CLDR 49.1 common archive in
# the offline cache (see tools/cldr_common_source.rb). OFFLINE tooling
# like bake_cldr.rb: CI never re-bakes; it verifies the seal.
#
#   ruby tools/bake_transforms.rb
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
DIRECTIONS = %w[forward backward both].freeze

def split_aliases(value)
  value.to_s.split(/\s+/).reject(&:empty?)
end

transforms = []
CldrCommonSource.glob("common/transforms/*.xml").sort.each do |path|
  base = File.basename(path, ".xml")
  doc = Moxml.new.parse(CldrCommonSource.read(path))
  nodes = doc.xpath("//transform")
  raise "#{path}: expected 1 transform, got #{nodes.size}" unless nodes.size == 1

  node = nodes[0]
  rules = node.xpath("./tRule")
  raise "#{path}: expected 1 tRule, got #{rules.size}" unless rules.size == 1

  # Internal transforms carry no alias attribute: the CLDR transform id
  # is the file name ("Bengali-InterIndic"), exactly as cldr-json
  # publishes its available list.
  alias_tokens = split_aliases(node["alias"])
  alias_tokens = [base] if alias_tokens.empty?

  backward_tokens = split_aliases(node["backwardAlias"])
  direction = node["direction"] || "both"
  raise "#{path}: unknown direction #{direction.inspect}" unless DIRECTIONS.include?(direction)

  source = node["source"]
  target = node["target"]
  raise "#{path}: transform has no source/target" if source.to_s.empty? || target.to_s.empty?

  variant = node["variant"]
  if direction == "both" && backward_tokens.empty?
    # A both-direction transform with no declared backwardAlias runs the
    # inverse under <target>-<source>[/<variant>] (the alias convention:
    # Cyrillic-Latin ↔ Latin-Cyrillic).
    derived = "#{target}-#{source}"
    derived += "/#{variant}" if variant && !variant.empty?
    backward_tokens = [derived]
  end

  record = {
    "id" => alias_tokens.first,
    "aliases" => alias_tokens,
    "backward_aliases" => backward_tokens,
    "source" => source,
    "target" => target,
    "direction" => direction,
    "visibility" => node["visibility"] || "external",
  }
  record["variant"] = variant if variant && !variant.empty?
  draft = node["draft"]
  record["draft"] = draft if draft && !draft.empty?
  rule = rules[0].text.to_s
  raise "#{path}: transform #{record['id']} has an empty tRule" if rule.strip.empty?

  record["rule"] = rule
  transforms << record
end

raise "no transforms baked" if transforms.empty?

ids = transforms.map { |t| t["id"] }
duplicates = ids.tally.select { |_id, count| count > 1 }.keys
raise "duplicate transform ids: #{duplicates.inspect}" unless duplicates.empty?

# The alias index: alias token => {"transform" => id, "direction" => ...}.
aliases = {}
transforms.each do |t|
  t["aliases"].each do |token|
    raise "alias #{token.inspect} claimed by #{aliases[token]['transform']} and #{t['id']}" if aliases.key?(token)

    aliases[token] = { "transform" => t["id"], "direction" => "forward" }
  end
  t["backward_aliases"].each do |token|
    if aliases.key?(token)
      raise "backward alias #{token.inspect} of #{t['id']} collides with #{aliases[token]['transform']}"
    end

    aliases[token] = { "transform" => t["id"], "direction" => "backward" }
  end
end

payload = {
  "cldr_release" => CLDR_RELEASE,
  "unicode_version" => UNICODE_VERSION,
  "properties_artifact" => "unicode-properties.json",
  "transforms" => transforms,
  "aliases" => aliases.sort.to_h,
}

path = File.expand_path("data/transforms.json", Dir.pwd)
File.write(path, JSON.generate(payload) << "\n")

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
pkg_manifest["artifacts"]["transforms.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

both = transforms.count { |t| t["direction"] == "both" }
internal = transforms.count { |t| t["visibility"] != "external" }
drafts = transforms.count { |t| t.key?("draft") }
puts "baked transforms: #{transforms.size} transforms (#{aliases.size} alias tokens; " \
     "#{both} both-direction, #{internal} internal, #{drafts} draft; " \
     "CLDR #{CLDR_RELEASE}, UCD #{UNICODE_VERSION}; #{File.size(path)} bytes)"
