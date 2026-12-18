# frozen_string_literal: true

# The windows-zones bake (rhoella/rhoella#224): the CLDR Windows time
# zone mapping from CLDR 49 cldr-core supplemental windowsZones.json
# (`supplemental.windowsZones.mapTimezones`) — the 142 Windows zone
# names mapped to IANA time zone identifiers per territory: 505 entries
# (the `001` default for every zone — Eastern Standard Time →
# America/New_York; the territory overrides — CA → America/Toronto
# America/Iqaluit, US → America/New_York America/Detroit …, BS →
# America/Nassau; the `ZZ` unknown-region entries; the 43 multi-id
# entries whose type carries several space-separated IANA ids).
# Sealed into the global data/windows-zones.json.
# OFFLINE tooling like bake_cldr.rb: CI never re-bakes; it verifies the
# seal.
#
#   ruby tools/bake_windows_zones.rb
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
SOURCE = File.join(TREE, "cldr-core", "supplemental", "windowsZones.json")

raise "missing #{SOURCE} — extract the cldr-json zip into the cache" unless File.file?(SOURCE)

source = JSON.parse(File.read(SOURCE)).dig("supplemental", "windowsZones", "mapTimezones")
raise "missing supplemental.windowsZones.mapTimezones in #{SOURCE}" unless source.is_a?(Array) && !source.empty?

zones = {}

source.each do |entry|
  zone = entry.is_a?(Hash) ? entry["mapZone"] : nil
  raise "malformed mapTimezones entry #{entry.inspect}" unless zone.is_a?(Hash)

  windows_id = zone["_other"]
  territory = zone["_territory"]
  type = zone["_type"]
  [windows_id, territory, type].each do |value|
    unless value.is_a?(String) && !value.empty?
      raise "malformed mapZone field in #{zone.inspect}"
    end
  end

  ids = type.split(" ")
  if ids.any?(&:empty?)
    raise "malformed type #{type.inspect} for #{windows_id} / #{territory}"
  end

  records = (zones[windows_id] ||= {})
  raise "duplicate mapZone #{windows_id} / #{territory}" if records.key?(territory)

  records[territory] = ids
end

zones.each do |windows_id, records|
  unless records.key?("001")
    raise "windows zone #{windows_id} has no 001 default"
  end

  zones[windows_id] = records.keys.sort.to_h { |territory| [territory, records[territory]] }
end

path = File.expand_path("data/windows-zones.json", Dir.pwd)
File.write(
  path,
  JSON.generate(
    "cldr_release" => CLDR_RELEASE,
    "zones" => zones.keys.sort.to_h { |windows_id| [windows_id, zones[windows_id]] }
  ) << "\n"
)

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
pkg_manifest["artifacts"]["windows-zones.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

entries = zones.sum { |_windows_id, records| records.size }
puts "baked windows zones: #{zones.size} zones, #{entries} map entries (CLDR #{CLDR_RELEASE})"
