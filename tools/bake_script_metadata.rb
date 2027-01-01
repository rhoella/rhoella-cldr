# frozen_string_literal: true

# The script-metadata bake (rhoella/rhoella#495, rhoella/rhoella-cldr#191):
# the CLDR 49.1 script metadata from cldr-core/scriptMetadata.json — the
# 184 scripts' writing-direction and casing facts (rtl, has_case,
# lb_letters, ime, shaping_req, id_usage, rank, age, sample_char, density,
# origin_country, likely_language). Sealed into the global
# data/script-metadata.json.
# OFFLINE tooling like bake_cldr.rb: CI never re-bakes; it verifies the
# seal.
#
#   ruby tools/bake_script_metadata.rb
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
SOURCE = File.join(TREE, "cldr-core", "scriptMetadata.json")

raise "missing #{SOURCE} — extract the cldr-json zip into the cache" unless File.file?(SOURCE)

source = JSON.parse(File.read(SOURCE))["scriptMetadata"]
raise "missing scriptMetadata in #{SOURCE}" unless source.is_a?(Hash) && !source.empty?

FLAGS = %w[YES NO UNKNOWN].freeze
ID_USAGES = %w[RECOMMENDED LIMITED_USE EXCLUSION UNKNOWN].freeze

# CLDR's `age` attribute is packed as major * 2^24 + minor * 2^16 — decoded
# to the "major.minor" string ("1.1").
def decode_age(value)
  raise "malformed age #{value.inspect}" unless value.is_a?(Hash) && value.keys == ["m_version_"] &&
                                                value["m_version_"].is_a?(Integer)

  packed = value["m_version_"]
  minor = (packed >> 16) & 0xFF
  "#{packed >> 24}.#{minor}"
end

def flag(value, field, code)
  unless FLAGS.include?(value)
    raise "unexpected #{field} #{value.inspect} on script #{code}"
  end

  value
end

scripts = source.keys.sort.to_h do |code|
  entry = source[code]
  raise "malformed scriptMetadata entry #{code.inspect}" unless entry.is_a?(Hash)

  unknown = entry.keys - %w[rank age sampleChar idUsage rtl lbLetters hasCase shapingReq ime density
                            originCountry likelyLanguage]
  raise "unknown field #{unknown.inspect} on script #{code}" unless unknown.empty?

  raise "malformed rank on #{code}" unless entry["rank"].is_a?(Integer)
  raise "empty sampleChar on #{code}" unless entry["sampleChar"].is_a?(String) && !entry["sampleChar"].empty?
  unless ID_USAGES.include?(entry["idUsage"])
    raise "unexpected idUsage #{entry['idUsage'].inspect} on #{code}"
  end
  raise "malformed shapingReq on #{code}" unless entry["shapingReq"].is_a?(String) && !entry["shapingReq"].empty?
  raise "malformed density on #{code}" unless entry["density"].is_a?(Integer)
  unless entry["originCountry"].is_a?(String) && !entry["originCountry"].empty?
    raise "malformed originCountry on #{code}"
  end
  unless entry["likelyLanguage"].is_a?(String) && !entry["likelyLanguage"].empty?
    raise "malformed likelyLanguage on #{code}"
  end

  record = {
    "rank" => entry["rank"],
    "age" => decode_age(entry["age"]),
    "sample_char" => entry["sampleChar"],
    "id_usage" => entry["idUsage"],
    "rtl" => flag(entry["rtl"], "rtl", code),
    "lb_letters" => flag(entry["lbLetters"], "lbLetters", code),
    "has_case" => flag(entry["hasCase"], "hasCase", code),
    "shaping_req" => entry["shapingReq"],
    "ime" => flag(entry["ime"], "ime", code),
    "density" => entry["density"],
    "origin_country" => entry["originCountry"],
    "likely_language" => entry["likelyLanguage"],
  }
  [code, record]
end

raise "script count #{scripts.size} != pinned 184" unless scripts.size == 184

# spot pins
raise "Latn metadata changed" unless scripts["Latn"]["rtl"] == "NO" && scripts["Latn"]["has_case"] == "YES" &&
                                    scripts["Latn"]["age"] == "1.1"
raise "Arab metadata changed" unless scripts["Arab"]["rtl"] == "YES" && scripts["Arab"]["has_case"] == "NO"

path = File.expand_path("data/script-metadata.json", Dir.pwd)
File.write(path, JSON.generate("cldr_release" => CLDR_RELEASE, "scripts" => scripts) << "\n")

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
pkg_manifest["artifacts"]["script-metadata.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked script metadata: #{scripts.size} scripts (CLDR #{CLDR_RELEASE}), #{File.size(path)} bytes"
