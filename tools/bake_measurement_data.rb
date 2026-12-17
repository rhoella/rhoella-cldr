# frozen_string_literal: true

# The measurement-data bake (rhoella/rhoella#212): the CLDR measurement
# vocabulary from CLDR 49 cldr-core supplemental measurementData.json —
# the territory-keyed measurementSystem table (001 metric; GB UK;
# LR US; MM UK; US US), the measurementSystem-category-temperature
# overrides (BS/BZ/KY/PR/PW US; LR/MM metric) and the paperSize table
# (001 A4; the US-Letter territories). Resolved per baked locale through
# the locale's region — its explicit region subtag, else the
# likelySubtags region, else 001 — with the temperature category
# override falling to the general system. Sealed into the global
# data/measurement-data.json. OFFLINE tooling like bake_cldr.rb: CI
# never re-bakes; it verifies the seal.
#
#   ruby tools/bake_measurement_data.rb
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
SOURCE = File.join(TREE, "cldr-core", "supplemental", "measurementData.json")
LIKELY_SOURCE = File.join(TREE, "cldr-core", "supplemental", "likelySubtags.json")

[SOURCE, LIKELY_SOURCE].each do |file|
  raise "missing #{file} — extract the cldr-json zip into the cache" unless File.file?(file)
end

SYSTEMS = %w[metric US UK].freeze

source = JSON.parse(File.read(SOURCE)).dig("supplemental", "measurementData")
raise "missing supplemental.measurementData in #{SOURCE}" unless source.is_a?(Hash)

measurement_system = source["measurementSystem"]
temperature_system = source["measurementSystem-category-temperature"]
paper_size = source["paperSize"]

raise "missing measurementSystem table" unless measurement_system.is_a?(Hash) && measurement_system["001"]
raise "missing paperSize table" unless paper_size.is_a?(Hash) && paper_size["001"]
raise "missing temperature table" unless temperature_system.is_a?(Hash) && !temperature_system.empty?

measurement_system.each do |region, system|
  unless SYSTEMS.include?(system)
    raise "unknown measurement system #{system.inspect} for #{region}"
  end
end
temperature_system.each do |region, system|
  unless SYSTEMS.include?(system)
    raise "unknown temperature system #{system.inspect} for #{region}"
  end
end
paper_size.each do |region, size|
  raise "malformed paper size #{size.inspect} for #{region}" unless size.is_a?(String) && !size.empty?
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

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
baked_locales = pkg_manifest["locales"]
raise "no baked locales in data/manifest.json" if baked_locales.empty?

locales = baked_locales.to_h do |locale|
  region = region_for(locale, likely)
  system = measurement_system[region] || measurement_system["001"]
  record = {
    "cldr_release" => CLDR_RELEASE,
    "locale" => locale,
    "region" => region,
    "measurement_system" => system,
    "temperature_system" => temperature_system[region] || system,
    "paper_size" => paper_size[region] || paper_size["001"],
  }
  [locale, record]
end

path = File.expand_path("data/measurement-data.json", Dir.pwd)
File.write(path, JSON.generate("cldr_release" => CLDR_RELEASE, "locales" => locales) << "\n")

pkg_manifest["artifacts"]["measurement-data.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked measurement data: #{locales.size} locales (CLDR #{CLDR_RELEASE})"
