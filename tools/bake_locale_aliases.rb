# frozen_string_literal: true

# The locale-aliases bake (rhoella/rhoella#215): the CLDR alias tables
# from CLDR 49 cldr-core supplemental aliases.json
# (`supplemental.metadata.alias`) preprocessed per TR35 Annex C (LocaleId
# Canonicalization) into the ordered Alias Rules and the BCP47
# legacy-rule map that canonical_locale applies:
#
#   * languageAlias (502): 475 valid languageIds become multimap rules
#     (iw → he, sh → sr-Latn, zh-guoyu → zh, und-hepburn-heploc →
#     und-alalc97); the 27 invalid languageIds (i-*, sgn-*, zh-cmn*,
#     en-GB-oed, no-bok, …) become the exact-match legacy rules;
#   * scriptAlias (1): Qaai → Zinh;
#   * territoryAlias (640): the valid region types (2-letter / 3-digit;
#     the alpha-3 overlongs are discarded per TR35) become rules, the
#     23 multi-replacement territories as a replacement set (resolved by
#     the Territory Exception at canonicalization time);
#   * variantAlias (2): heploc → alalc97, polytoni → polyton.
#
# The rules are ordered by the TR35 comparator: total type field value
# count (greater first), then by non-empty field presence in L, S, R, V
# order (present first), then by the field value sets compared as sorted
# subtag sequences in the same field order. Sealed into the global
# data/locale-aliases.json. OFFLINE tooling like bake_cldr.rb: CI never
# re-bakes; it verifies the seal.
#
#   ruby tools/bake_locale_aliases.rb
#
# After EVERY bake: ruby tools/bake_delta.rb [previous-tag] — the
# machine-readable delta vs the previous release; CI fails when the
# committed delta.json is stale.

require "digest"
require "json"
require_relative "cache_dir"

CLDR_RELEASE = ENV.fetch("CLDR_RELEASE", "49.0.0")
CLDR_CACHE_DIR = RhoellaCache.subdir("cldr", env_var: "CLDR_CACHE", legacy_dir: ".cldr-cache")
TREE = File.join(CLDR_CACHE_DIR, "cldr-json-#{CLDR_RELEASE}")
SOURCE = File.join(TREE, "cldr-core", "supplemental", "aliases.json")

raise "missing #{SOURCE} — extract the cldr-json zip into the cache" unless File.file?(SOURCE)

alias_data = JSON.parse(File.read(SOURCE)).dig("supplemental", "metadata", "alias")
raise "missing supplemental.metadata.alias in #{SOURCE}" unless alias_data.is_a?(Hash)

language_alias = alias_data["languageAlias"]
script_alias = alias_data["scriptAlias"]
territory_alias = alias_data["territoryAlias"]
variant_alias = alias_data["variantAlias"]
[language_alias, script_alias, territory_alias, variant_alias].each do |table|
  raise "missing alias table in #{SOURCE}" unless table.is_a?(Hash) && !table.empty?
end

LANG = /\A([a-z]{2,3}|[a-z]{5,8})\z/
SCRIPT = /\A[A-Z][a-z]{3}\z/
REGION = /\A([A-Z]{2}|[0-9]{3})\z/
VARIANT = /\A([a-z0-9]{5,8}|[0-9][a-z0-9]{3})\z/

# The strict TR35 unicode_language_id parse into field value sets (the
# multimap interpretation: und = the empty language set).
def fields_of(id)
  parts = id.split("-")
  return nil if parts.empty?

  index = 0
  language = nil
  if parts[0] == "und"
    index = 1
  elsif parts[0].match?(LANG)
    language = parts[0]
    index = 1
  else
    return nil
  end
  script = nil
  if index < parts.size && parts[index].match?(SCRIPT)
    script = parts[index]
    index += 1
  end
  region = nil
  if index < parts.size && parts[index].match?(REGION)
    region = parts[index]
    index += 1
  end
  variants = parts[index..] || []
  return nil unless variants.all? { |variant| variant.match?(VARIANT) }

  {
    "l" => language ? [language] : [],
    "s" => script ? [script] : [],
    "r" => region ? [region] : [],
    "v" => variants,
  }
end

def single!(fields, field, label)
  if fields[field].size > 1
    raise "#{label}: field #{field} carries #{fields[field].size} values"
  end
end

rules = []
legacy = {}

language_alias.each do |type, entry|
  replacement = entry["_replacement"]
  raise "malformed languageAlias #{type.inspect}" unless replacement.is_a?(String) && !replacement.empty?

  type_fields = fields_of(type)
  if type_fields.nil?
    lowered = type.downcase
    raise "legacy collision for #{type.inspect}" if legacy.key?(lowered)

    legacy[lowered] = replacement
    next
  end
  repl_fields = fields_of(replacement)
  raise "malformed languageAlias replacement #{type.inspect} → #{replacement.inspect}" unless repl_fields

  %w[l s r].each { |f| single!(repl_fields, f, "languageAlias #{type}") }
  rules << { "type" => type_fields, "repl" => repl_fields }
end

script_alias.each do |code, entry|
  replacement = entry["_replacement"]
  unless code.is_a?(String) && code.match?(SCRIPT) && replacement.is_a?(String) && replacement.match?(SCRIPT)
    raise "malformed scriptAlias #{code.inspect} → #{replacement.inspect}"
  end

  rules << {
    "type" => { "l" => [], "s" => [code], "r" => [], "v" => [] },
    "repl" => { "l" => [], "s" => [replacement], "r" => [], "v" => [] },
  }
end

territory_alias.each do |code, entry|
  replacement = entry["_replacement"]
  # Invalid region subtags (the alpha-3 overlongs) are discarded per TR35.
  next unless code.is_a?(String) && code.match?(REGION)

  replacements = replacement.to_s.split(" ")
  unless replacements.any? && replacements.all? { |r| r.match?(REGION) }
    raise "malformed territoryAlias #{code.inspect} → #{replacement.inspect}"
  end
  rules << {
    "type" => { "l" => [], "s" => [], "r" => [code], "v" => [] },
    "repl" => { "l" => [], "s" => [], "r" => replacements, "v" => [] },
  }
end

variant_alias.each do |code, entry|
  replacement = entry["_replacement"]
  unless code.is_a?(String) && code.match?(VARIANT) &&
         replacement.is_a?(String) && replacement.match?(VARIANT)
    raise "malformed variantAlias #{code.inspect} → #{replacement.inspect}"
  end

  rules << {
    "type" => { "l" => [], "s" => [], "r" => [], "v" => [code] },
    "repl" => { "l" => [], "s" => [], "r" => [], "v" => [replacement] },
  }
end

# The TR35 Alias Rule order (Annex C preprocessing): total type field
# value count (greater first); then non-empty field presence in L, S, R,
# V order (present first); then the field value sets as sorted subtag
# sequences in the same field order, by code point.
def compare_rules(left, right)
  left_type = left["type"]
  right_type = right["type"]
  fields = %w[l s r v]
  left_size = fields.sum { |f| left_type[f].size }
  right_size = fields.sum { |f| right_type[f].size }
  return right_size <=> left_size if left_size != right_size

  fields.each do |field|
    left_present = !left_type[field].empty?
    right_present = !right_type[field].empty?
    return left_present ? -1 : 1 if left_present != right_present
  end

  fields.each do |field|
    left_values = left_type[field].sort
    right_values = right_type[field].sort
    next if left_values == right_values

    common = [left_values.size, right_values.size].min
    index = 0
    index += 1 while index < common && left_values[index] == right_values[index]
    return left_values[index] <=> right_values[index] if index < common

    return left_values.size <=> right_values.size
  end
  0
end

rules.sort! { |left, right| compare_rules(left, right) }

path = File.expand_path("data/locale-aliases.json", Dir.pwd)
File.write(
  path,
  JSON.generate(
    "cldr_release" => CLDR_RELEASE,
    "legacy" => legacy.keys.sort.to_h { |key| [key, legacy[key]] },
    "rules" => rules
  ) << "\n"
)

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
pkg_manifest["artifacts"]["locale-aliases.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked locale aliases: #{rules.size} rules, #{legacy.size} legacy rules (CLDR #{CLDR_RELEASE})"
