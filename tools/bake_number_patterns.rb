# frozen_string_literal: true

# The number-patterns bake (rhoella/rhoella#436): the remaining CLDR
# number config beside the decimal / percent / currency patterns of
# number-symbols.json — the scientific format pattern, the rational
# (fraction) patterns and the misc patterns (approximately / atLeast /
# atMost / range), from CLDR 49 cldr-numbers-full main/<locale>/
# numbers.json (the latn numbering system, default per number-symbols).
# Sealed into the global data/number-patterns.json. OFFLINE tooling
# like bake_cldr.rb: CI never re-bakes; it verifies the seal.
#
#   ruby tools/bake_number_patterns.rb
#
# After EVERY bake: ruby tools/bake_delta.rb [previous-tag] — the
# machine-readable delta vs the previous release; CI fails when the
# committed delta.json is stale.

require "digest"
require "json"
require_relative "cache_dir"

CLDR_RELEASE = ENV.fetch("CLDR_RELEASE", "49.1.0")
CLDR_CACHE_DIR = RhoellaCache.subdir("cldr", env_var: "CLDR_CACHE", legacy_dir: ".cldr-cache")
TREE = File.join(CLDR_CACHE_DIR, "cldr-json-#{CLDR_RELEASE}")
NUMBERS_DIR = File.join(TREE, "cldr-numbers-full", "main")

raise "missing #{NUMBERS_DIR} — extract the cldr-json zip into the cache" unless File.directory?(NUMBERS_DIR)

MISC_KEYS = %w[approximately atLeast atMost range].freeze

# The locale's numbers.json through the subtag ladder (en-US -> en;
# zh-Hant-TW -> zh-Hant -> zh), as [ladder_locale, parsed numbers].
def inherited_numbers(locale)
  parts = locale.split("-")
  until parts.empty?
    candidate = parts.join("-")
    path = File.join(NUMBERS_DIR, candidate, "numbers.json")
    if File.file?(path)
      numbers = JSON.parse(File.read(path)).dig("main", candidate, "numbers")
      return [candidate, numbers] if numbers
    end
    parts.pop
  end
  nil
end

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
baked_locales = pkg_manifest["locales"]
raise "no baked locales in data/manifest.json" if baked_locales.empty?

locales = {}
baked_locales.each do |locale|
  found, numbers = inherited_numbers(locale)
  raise "no numbers.json for #{locale} (or its parents)" unless found

  scientific = numbers.dig("scientificFormats-numberSystem-latn", "standard")
  rational = numbers["rationalFormats-numberSystem-latn"] || {}
  misc = numbers["miscPatterns-numberSystem-latn"] || {}
  %w[rationalPattern integerAndRationalPattern rationalUsage].each do |key|
    raise "missing rationalFormats.#{key} for #{locale}" if rational[key].to_s.empty?
  end
  raise "missing rationalFormats.integerAndRationalPattern-alt-superSub for #{locale}" unless rational.key?("integerAndRationalPattern-alt-superSub")
  MISC_KEYS.each do |key|
    raise "missing miscPatterns.#{key} for #{locale}" if misc[key].to_s.empty?
  end

  record = {
    "cldr_release" => CLDR_RELEASE,
    "locale" => locale,
    "scientific_pattern" => scientific,
    "rational_pattern" => rational["rationalPattern"],
    "rational_integer_pattern" => rational["integerAndRationalPattern"],
    "rational_integer_pattern_alt" => rational["integerAndRationalPattern-alt-superSub"],
    "rational_usage" => rational["rationalUsage"],
    "misc_patterns" => MISC_KEYS.to_h { |key| [key, misc[key]] },
  }
  record["inherited_from"] = found unless found == locale
  locales[locale] = record
end

path = File.expand_path("data/number-patterns.json", Dir.pwd)
File.write(path, JSON.generate("cldr_release" => CLDR_RELEASE, "locales" => locales) << "\n")

pkg_manifest["artifacts"]["number-patterns.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked number patterns: #{locales.size} locales (CLDR #{CLDR_RELEASE})"
