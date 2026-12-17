# frozen_string_literal: true

# The unit-preferences bake (rhoella/rhoella#202): the CLDR territory
# unit preferences from CLDR 49 cldr-core supplemental
# unitPreferenceData.json — the category → usage → ranked unit list
# tables (`{"unit": "kilometer", "geq": 0.9}` …, the `geq` threshold in
# the listed unit), resolved per baked locale through the locale's
# region (explicit region subtag → likelySubtags region → 001), with
# the 001 default when the region has no entry. Sealed into the global
# data/unit-preferences.json. OFFLINE tooling like bake_cldr.rb: CI
# never re-bakes; it verifies the seal.
#
#   ruby tools/bake_unit_preferences.rb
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
SOURCE = File.join(TREE, "cldr-core", "supplemental", "unitPreferenceData.json")
LIKELY_SOURCE = File.join(TREE, "cldr-core", "supplemental", "likelySubtags.json")

[SOURCE, LIKELY_SOURCE].each do |file|
  raise "missing #{file} — extract the cldr-json zip into the cache" unless File.file?(file)
end

source = JSON.parse(File.read(SOURCE))
categories = source.dig("supplemental", "unitPreferenceData")
unless categories.is_a?(Hash) && !categories.empty?
  raise "missing supplemental.unitPreferenceData in #{SOURCE}"
end

likely = JSON.parse(File.read(LIKELY_SOURCE)).dig("supplemental", "likelySubtags")
raise "missing supplemental.likelySubtags in #{LIKELY_SOURCE}" unless likely.is_a?(Hash)

# The locale's subtag parse: language, script (4 alpha), region (2 alpha
# or 3 digit).
def subtags(locale)
  parts = locale.split("-")
  language = parts.first
  script = parts[1..].find { |part| part.size == 4 && part.match?(/\A[A-Za-z]+\z/) }
  region = parts[1..].find do |part|
    (part.size == 2 && part.match?(/\A[A-Za-z]+\z/)) || part.match?(/\A\d{3}\z/)
  end
  [language, script, region]
end

# The locale's region: the explicit region subtag when present, else the
# likelySubtags region (language-script, then language), else 001.
def region_for(locale, likely)
  language, script, region = subtags(locale)
  return region if region

  candidates = script ? ["#{language}-#{script}", language] : [language]
  resolved = candidates.filter_map { |key| likely[key] }.first
  return "001" unless resolved

  subtags(resolved)[2] || "001"
end

def preference_list(list, label)
  raise "#{label}: missing ranked units" unless list.is_a?(Array) && !list.empty?

  list.map do |entry|
    raise "#{label}: ranked unit is not an object" unless entry.is_a?(Hash)

    extra = entry.keys - %w[unit geq]
    raise "#{label}: unexpected ranked-unit keys #{extra.inspect}" unless extra.empty?

    unit = entry["unit"]
    raise "#{label}: missing unit" unless unit.is_a?(String) && !unit.empty?

    kept = { "unit" => unit }
    if entry.key?("geq")
      geq = entry["geq"]
      raise "#{label}: non-numeric geq #{geq.inspect}" unless geq.is_a?(Numeric)
      raise "#{label}: negative geq #{geq.inspect}" if geq.negative?

      kept["geq"] = geq
    end
    kept
  end
end

# The validated tables, categories and usages sorted for determinism.
tables = categories.keys.sort.to_h do |category|
  usages = categories[category]
  raise "category #{category.inspect} has no usages" unless usages.is_a?(Hash) && !usages.empty?
  raise "category #{category.inspect} has no default usage" unless usages.key?("default")

  [category, usages.keys.sort.to_h do |usage|
    regions = usages[usage]
    label = "#{category}/#{usage}"
    raise "#{label}: no region table" unless regions.is_a?(Hash) && !regions.empty?
    raise "#{label}: no 001 region" unless regions.key?("001")

    [usage, regions.keys.sort.to_h do |region|
      [region, preference_list(regions[region], "#{label}/#{region}")]
    end]
  end]
end

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
baked_locales = pkg_manifest["locales"]
raise "no baked locales in data/manifest.json" if baked_locales.empty?

locales = baked_locales.to_h do |locale|
  region = region_for(locale, likely)
  record = tables.to_h do |category, usages|
    [category, usages.to_h do |usage, by_region|
      [usage, by_region[region] || by_region["001"]]
    end]
  end
  [locale, record]
end

path = File.expand_path("data/unit-preferences.json", Dir.pwd)
File.write(path, JSON.generate("cldr_release" => CLDR_RELEASE, "locales" => locales) << "\n")

pkg_manifest["artifacts"]["unit-preferences.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked unit preferences: #{locales.size} locales, #{tables.size} categories " \
     "(CLDR #{CLDR_RELEASE})"
