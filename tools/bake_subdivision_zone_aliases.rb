# frozen_string_literal: true

# The subdivision and zone alias bake (rhoella/rhoella#242): the two
# CLDR 49 alias tables `canonical_locale` (locale-aliases.json) does
# not carry — `subdivisionAlias` (147: `cn11` → `cnbj`, `lud` →
# `lucl ludi lurd luvd luwi`, reasons deprecated/overlong) and
# `zoneAlias` (41 flat zone ids: `Africa/Timbuktu` → `Africa/Bamako`,
# `America/Montreal` → `America/Toronto`, `CST6CDT` → `America/Chicago`,
# `SystemV/PST8` → …) — from cldr-core supplemental aliases.json
# (`supplemental.metadata.alias`). Sealed into the global
# data/subdivision-zone-aliases.json.
# OFFLINE tooling like bake_cldr.rb: CI never re-bakes; it verifies the
# seal.
#
#   ruby tools/bake_subdivision_zone_aliases.rb
#
# After EVERY bake: ruby tools/bake_delta.rb [previous-tag] — the
# machine-readable delta vs the previous release; CI fails when the
# committed delta.json is stale.

require "digest"
require "json"
require_relative "cache_dir"

CLDR_RELEASE = ENV.fetch("CLDR_RELEASE", "49.0.0")
CLDR_CACHE_DIR = RhoellaCache.subdir("cldr", env_var: "CLDR_CACHE", legacy_dir: ".cldr-cache")
ALIASES_SOURCE = File.join(CLDR_CACHE_DIR, "cldr-json-#{CLDR_RELEASE}",
                           "cldr-core", "supplemental", "aliases.json")

raise "missing #{ALIASES_SOURCE} — extract the cldr-json zip into the cache" unless File.file?(ALIASES_SOURCE)

alias_data = JSON.parse(File.read(ALIASES_SOURCE)).dig("supplemental", "metadata", "alias")
raise "missing supplemental.metadata.alias in #{ALIASES_SOURCE}" unless alias_data.is_a?(Hash)

subdivision_alias = alias_data["subdivisionAlias"]
zone_alias = alias_data["zoneAlias"]
[subdivision_alias, zone_alias].each do |table|
  raise "missing alias table in #{ALIASES_SOURCE}" unless table.is_a?(Hash) && !table.empty?
end

def normalize_alias(entry, context)
  raise "malformed alias entry for #{context}: #{entry.inspect}" unless entry.is_a?(Hash)

  replacement = entry["_replacement"]
  unless replacement.is_a?(String) && !replacement.empty?
    raise "malformed replacement for #{context}: #{replacement.inspect}"
  end

  record = { "replacement" => replacement }
  reason = entry["_reason"]
  if reason
    unless reason.is_a?(String) && !reason.empty?
      raise "malformed reason for #{context}: #{reason.inspect}"
    end

    record["reason"] = reason
  end
  record
end

subdivisions = {}
subdivision_alias.each do |code, entry|
  raise "malformed subdivision code #{code.inspect}" unless code.is_a?(String) && code.match?(/\A[a-z0-9]+\z/)

  subdivisions[code] = normalize_alias(entry, "subdivision #{code}")
end

zones = {}
zone_alias.each do |top, entry|
  raise "malformed zone alias entry for #{top.inspect}" unless entry.is_a?(Hash)

  if entry.key?("_replacement")
    raise "malformed zone id #{top.inspect}" unless top.match?(%r{\A[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+)*\z})

    zones[top] = normalize_alias(entry, "zone #{top}")
  else
    entry.each do |city, record|
      raise "malformed zone id #{top}/#{city}" unless city.is_a?(String) && !city.empty?

      zones["#{top}/#{city}"] = normalize_alias(record, "zone #{top}/#{city}")
    end
  end
end

raise "no subdivision aliases baked" if subdivisions.empty?
raise "no zone aliases baked" if zones.empty?

path = File.expand_path("data/subdivision-zone-aliases.json", Dir.pwd)
File.write(
  path,
  JSON.generate(
    "cldr_release" => CLDR_RELEASE,
    "subdivision_aliases" => subdivisions.keys.sort.to_h { |code| [code, subdivisions[code]] },
    "zone_aliases" => zones.keys.sort.to_h { |zone| [zone, zones[zone]] }
  ) << "\n"
)

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
pkg_manifest["artifacts"]["subdivision-zone-aliases.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked subdivision/zone aliases: #{subdivisions.size} subdivision aliases, " \
     "#{zones.size} zone aliases (CLDR #{CLDR_RELEASE})"
