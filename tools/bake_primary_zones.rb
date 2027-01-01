# frozen_string_literal: true

# The primary-zones bake (rhoella/rhoella#495, rhoella/rhoella-cldr#191):
# the CLDR 49.1 primary time zone per territory from cldr-core
# supplemental primaryZones.json — the 11 territories CLDR names with a
# primary zone (CL, CN, DE, EC, ES, MH, MY, NZ, PT, UA, UZ). Sealed into
# the global data/primary-zones.json.
# OFFLINE tooling like bake_cldr.rb: CI never re-bakes; it verifies the
# seal.
#
#   ruby tools/bake_primary_zones.rb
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
SOURCE = File.join(TREE, "cldr-core", "supplemental", "primaryZones.json")

raise "missing #{SOURCE} — extract the cldr-json zip into the cache" unless File.file?(SOURCE)

source = JSON.parse(File.read(SOURCE)).dig("supplemental", "primaryZones")
raise "missing supplemental.primaryZones in #{SOURCE}" unless source.is_a?(Hash) && !source.empty?

zones = source.keys.sort.to_h do |territory|
  zone = source[territory]
  raise "malformed primaryZones value #{zone.inspect} for #{territory}" unless zone.is_a?(String) && !zone.empty?

  [territory, zone]
end

raise "primary zone count #{zones.size} != pinned 11" unless zones.size == 11

# spot pins
raise "DE primary zone changed" unless zones["DE"] == "Europe/Berlin"
raise "UA primary zone changed" unless zones["UA"] == "Europe/Kiev"

path = File.expand_path("data/primary-zones.json", Dir.pwd)
File.write(path, JSON.generate("cldr_release" => CLDR_RELEASE, "zones" => zones) << "\n")

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
pkg_manifest["artifacts"]["primary-zones.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked primary zones: #{zones.size} territories (CLDR #{CLDR_RELEASE}), #{File.size(path)} bytes"
