# frozen_string_literal: true

# The territory-info bake (rhoella/rhoella#495, rhoella/rhoella-cldr#191):
# the CLDR 49.1 territory information from cldr-core supplemental
# territoryInfo.json — the 258 territories' population, GDP and literacy,
# and each territory's language population records (population percent,
# the optional writing and literacy percents, and the official status:
# official / official_regional / de_facto_official; the unknown-region
# record ZZ carries no languages). Sealed into the global
# data/territory-info.json.
# OFFLINE tooling like bake_cldr.rb: CI never re-bakes; it verifies the
# seal.
#
#   ruby tools/bake_territory_info.rb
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
SOURCE = File.join(TREE, "cldr-core", "supplemental", "territoryInfo.json")

raise "missing #{SOURCE} — extract the cldr-json zip into the cache" unless File.file?(SOURCE)

source = JSON.parse(File.read(SOURCE)).dig("supplemental", "territoryInfo")
raise "missing supplemental.territoryInfo in #{SOURCE}" unless source.is_a?(Hash) && !source.empty?

INT_RE = /\A\d+\z/
NUM_RE = /\A\d+(?:\.\d+)?\z/

def int_field(value, field, code)
  unless value.is_a?(String) && INT_RE.match?(value)
    raise "malformed #{field} #{value.inspect} on territory #{code}"
  end

  value.to_i
end

def percent_field(value, field, code)
  unless value.is_a?(String) && NUM_RE.match?(value)
    raise "malformed #{field} #{value.inspect} on territory #{code}"
  end

  value.to_f
end

territories = source.keys.sort.to_h do |code|
  entry = source[code]
  raise "malformed territoryInfo entry #{code.inspect}" unless entry.is_a?(Hash)

  unknown = entry.keys - %w[_population _gdp _literacyPercent languagePopulation]
  raise "unknown field #{unknown.inspect} on territory #{code}" unless unknown.empty?

  languages_src = entry["languagePopulation"] || {}
  raise "malformed languagePopulation on #{code}" unless languages_src.is_a?(Hash)

  languages = languages_src.keys.sort.to_h do |lang|
    rec = languages_src[lang]
    raise "malformed language record #{lang} on #{code}" unless rec.is_a?(Hash)

    extra = rec.keys - %w[_populationPercent _officialStatus _writingPercent _literacyPercent]
    raise "unknown language field #{extra.inspect} on #{code}/#{lang}" unless extra.empty?

    language = { "population_percent" => percent_field(rec["_populationPercent"], "populationPercent", "#{code}/#{lang}") }
    if rec.key?("_officialStatus")
      status = rec["_officialStatus"]
      unless status.is_a?(String) && %w[official official_regional de_facto_official].include?(status)
        raise "unexpected official status #{status.inspect} on #{code}/#{lang}"
      end

      language["official_status"] = status
    end
    if rec.key?("_writingPercent")
      language["writing_percent"] = percent_field(rec["_writingPercent"], "writingPercent", "#{code}/#{lang}")
    end
    if rec.key?("_literacyPercent")
      language["literacy_percent"] = percent_field(rec["_literacyPercent"], "literacyPercent", "#{code}/#{lang}")
    end
    [lang, language]
  end

  record = {
    "population" => int_field(entry["_population"], "population", code),
    "gdp" => int_field(entry["_gdp"], "gdp", code),
    "literacy_percent" => percent_field(entry["_literacyPercent"], "literacyPercent", code),
    "languages" => languages,
  }
  [code, record]
end

language_count = territories.values.sum { |r| r["languages"].size }
raise "territory count #{territories.size} != pinned 258" unless territories.size == 258
raise "language record count #{language_count} != pinned 1630" unless language_count == 1630

# spot pins
raise "DE record changed" unless territories.dig("DE", "population") == 84_119_100 &&
                                 territories.dig("DE", "languages", "de") ==
                                   { "population_percent" => 91.0, "official_status" => "official" }
raise "US population changed" unless territories.dig("US", "population") == 341_963_000

path = File.expand_path("data/territory-info.json", Dir.pwd)
File.write(path, JSON.generate("cldr_release" => CLDR_RELEASE, "territories" => territories) << "\n")

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
pkg_manifest["artifacts"]["territory-info.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked territory info: #{territories.size} territories, #{language_count} language records " \
     "(CLDR #{CLDR_RELEASE}), #{File.size(path)} bytes"
