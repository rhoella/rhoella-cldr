# frozen_string_literal: true

# The time-data bake (rhoella/rhoella#196): the CLDR timeData from CLDR
# 49 cldr-core supplemental timeData.json — the per-region hour-cycle
# preference (`preferred`: the hour cycle the 'j' skeleton symbol
# selects; `allowed`: the hour-cycle tokens in preference order, the
# 'C' selection order). The keys are territory codes and locale-ID
# overrides (fr-CA, en-001, hi-IN …): the lookup is the locale-ID
# override (language-region, the locale's effective region), else the
# region's entry, else 001. Sealed into the global data/time-data.json.
# OFFLINE tooling like bake_cldr.rb: CI never re-bakes; it verifies the
# seal.
#
#   ruby tools/bake_time_data.rb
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
SOURCE = File.join(TREE, "cldr-core", "supplemental", "timeData.json")
LIKELY_SOURCE = File.join(TREE, "cldr-core", "supplemental", "likelySubtags.json")

[SOURCE, LIKELY_SOURCE].each do |file|
  raise "missing #{file} — extract the cldr-json zip into the cache" unless File.file?(file)
end

PREFERRED_TOKENS = %w[H h K k].freeze
ALLOWED_TOKENS = /\A[HhkK](?:[bB])?\z/

source = JSON.parse(File.read(SOURCE))
table = source.dig("supplemental", "timeData")
raise "missing supplemental.timeData in #{SOURCE}" unless table.is_a?(Hash)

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

def time_record(table, key)
  entry = table[key]
  raise "missing timeData entry for #{key}" unless entry.is_a?(Hash)

  preferred = entry["_preferred"]
  allowed = entry["_allowed"].to_s.split(" ")
  unless PREFERRED_TOKENS.include?(preferred)
    raise "unknown timeData preferred #{preferred.inspect} for #{key}"
  end
  raise "empty timeData allowed for #{key}" if allowed.empty?

  allowed.each do |token|
    raise "unknown timeData token #{token.inspect} for #{key}" unless token.match?(ALLOWED_TOKENS)
  end

  { "preferred" => preferred, "allowed" => allowed }
end

# The locale-ID override (language-region, the effective region) first,
# then the region's entry, then 001.
def time_entry(table, locale, likely)
  language, = subtags(locale)
  region = region_for(locale, likely)
  key = ["#{language}-#{region}", region, "001"].find { |candidate| table.key?(candidate) }
  raise "no timeData entry for #{locale}" unless key

  time_record(table, key)
end

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
baked_locales = pkg_manifest["locales"]
raise "no baked locales in data/manifest.json" if baked_locales.empty?

locales = baked_locales.to_h do |locale|
  [locale, time_entry(table, locale, likely)]
end

path = File.expand_path("data/time-data.json", Dir.pwd)
File.write(path, JSON.generate("cldr_release" => CLDR_RELEASE, "locales" => locales) << "\n")

pkg_manifest["artifacts"]["time-data.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked time data: #{locales.size} locales (CLDR #{CLDR_RELEASE})"
