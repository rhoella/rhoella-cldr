# frozen_string_literal: true

# The numbering-systems bake (rhoella/rhoella#218): the CLDR numbering
# system registry from CLDR 49 cldr-core supplemental numberingSystems.json
# — the 97 systems: 78 numeric (a 10-character `_digits` string: latn
# 0123456789, arab ٠١٢٣٤٥٦٧٨٩, the astral-plane systems adlm/ahom/bhks …)
# and 19 algorithmic (an RBNF `_rules` reference: roman, hans,
# armenian-upper, zh/SpelloutRules/spellout-cardinal …) — plus the
# per-baked-locale record from cldr-numbers-full/main/<locale>/numbers.json:
# `defaultNumberingSystem` (bn → beng, my → mymr, ar → latn) and
# `otherNumberingSystems` (native / traditional / finance: zh → native
# hanidec, traditional hans, finance hansfin; ja → native latn,
# traditional jpan, finance jpanfin), resolved through the subtag ladder
# (en-US → en). Sealed into the global data/numbering-systems.json.
# OFFLINE tooling like bake_cldr.rb: CI never re-bakes; it verifies the
# seal.
#
#   ruby tools/bake_numbering_systems.rb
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
SOURCE = File.join(TREE, "cldr-core", "supplemental", "numberingSystems.json")
NUMBERS_DIR = File.join(TREE, "cldr-numbers-full", "main")

raise "missing #{SOURCE} — extract the cldr-json zip into the cache" unless File.file?(SOURCE)
raise "missing #{NUMBERS_DIR} — extract the cldr-json zip into the cache" unless File.directory?(NUMBERS_DIR)

registry = JSON.parse(File.read(SOURCE)).dig("supplemental", "numberingSystems")
raise "missing supplemental.numberingSystems in #{SOURCE}" unless registry.is_a?(Hash) && !registry.empty?

TYPES = %w[numeric algorithmic].freeze
OTHER_KINDS = %w[native traditional finance].freeze

# The registry: numeric systems carry _digits (exactly ten characters);
# algorithmic systems carry _rules (a ruleset name or a
# locale/group/ruleset reference). Anything else is a malformed source.
systems = registry.keys.sort.to_h do |code|
  entry = registry[code]
  type = entry["_type"]
  unless TYPES.include?(type)
    raise "unknown numbering system type #{type.inspect} for #{code}"
  end

  if type == "numeric"
    digits = entry["_digits"]
    unless digits.is_a?(String) && digits.chars.size == 10
      raise "malformed digits for numbering system #{code}: #{digits.inspect}"
    end

    raise "numeric numbering system #{code} carries _rules" if entry.key?("_rules")

    [code, { "type" => type, "digits" => digits }]
  else
    rules = entry["_rules"]
    unless rules.is_a?(String) && !rules.empty?
      raise "malformed rules for numbering system #{code}: #{rules.inspect}"
    end

    raise "algorithmic numbering system #{code} carries _digits" if entry.key?("_digits")

    [code, { "type" => type, "rules" => rules }]
  end
end

# The locale's numbers.json through the subtag ladder (en-US -> en), as
# [ladder_locale, numbers-document].
def numbers_for(locale)
  parts = locale.split("-")
  parts.length.downto(1) do |n|
    candidate = parts[0...n].join("-")
    path = File.join(NUMBERS_DIR, candidate, "numbers.json")
    next unless File.file?(path)

    return [candidate, JSON.parse(File.read(path)).dig("main", candidate, "numbers")]
  end
  raise "missing cldr-numbers-full/main for #{locale} (or its parents)"
end

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
baked_locales = pkg_manifest["locales"]
raise "no baked locales in data/manifest.json" if baked_locales.empty?

locales = baked_locales.to_h do |locale|
  found, numbers = numbers_for(locale)
  raise "missing numbers document for #{locale}" unless numbers.is_a?(Hash)

  default = numbers["defaultNumberingSystem"]
  unless default.is_a?(String) && systems.key?(default)
    raise "unknown default numbering system #{default.inspect} for #{locale}"
  end

  other = numbers["otherNumberingSystems"] || {}
  raise "malformed otherNumberingSystems for #{locale}" unless other.is_a?(Hash)

  other.each do |kind, system|
    unless OTHER_KINDS.include?(kind)
      raise "unknown otherNumberingSystems kind #{kind.inspect} for #{locale}"
    end
    unless system.is_a?(String) && systems.key?(system)
      raise "unknown other numbering system #{system.inspect} for #{locale}"
    end
  end

  record = {
    "cldr_release" => CLDR_RELEASE,
    "locale" => locale,
    "default_numbering_system" => default,
    "other_numbering_systems" => other,
  }
  record["inherited_from"] = found unless found == locale
  [locale, record]
end

path = File.expand_path("data/numbering-systems.json", Dir.pwd)
File.write(
  path,
  JSON.generate(
    "cldr_release" => CLDR_RELEASE,
    "systems" => systems,
    "locales" => locales
  ) << "\n"
)

pkg_manifest["artifacts"]["numbering-systems.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

numeric = systems.count { |_code, record| record["type"] == "numeric" }
puts "baked numbering systems: #{systems.size} systems " \
     "(#{numeric} numeric, #{systems.size - numeric} algorithmic), " \
     "#{locales.size} locales (CLDR #{CLDR_RELEASE})"
