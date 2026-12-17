# frozen_string_literal: true

# The territory-containment bake (rhoella/rhoella#221): the CLDR
# territory containment hierarchy from CLDR 49 cldr-core supplemental
# territoryContainment.json — the 35 container records (001 World →
# 019 002 150 142 009; 019 Americas → 021 013 029 005; 021 Northern
# America → BM CA GL PM US; …) plus the two status channels: the
# grouping-attribute containers (003, 202, 419, EU, EZ, UN — the
# `_grouping: "true"` records) and the status child lists — the
# `<code>-status-grouping` entries (001 → EU EZ UN, 002 → 202,
# 019 → 003 419) and the `<code>-status-deprecated` entries (001 → QU,
# 017 → ZR, 029 → AN, 035 → BU TP, 039 → CS YU, 145 → NT YD, 151 → SU,
# 155 → DD FX). Sealed into the global data/territory-containment.json.
# OFFLINE tooling like bake_cldr.rb: CI never re-bakes; it verifies the
# seal.
#
#   ruby tools/bake_territory_containment.rb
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
SOURCE = File.join(TREE, "cldr-core", "supplemental", "territoryContainment.json")

raise "missing #{SOURCE} — extract the cldr-json zip into the cache" unless File.file?(SOURCE)

source = JSON.parse(File.read(SOURCE)).dig("supplemental", "territoryContainment")
raise "missing supplemental.territoryContainment in #{SOURCE}" unless source.is_a?(Hash) && !source.empty?

GROUPING_SUFFIX = "-status-grouping"
DEPRECATED_SUFFIX = "-status-deprecated"

# The cldr-json document keys the XML groups by type: a bare code is the
# main containment record; `<code>-status-grouping` / `<code>-status-deprecated`
# are the status child lists of that container.
main = {}
grouping_status = {}
deprecated_status = {}

source.each do |key, entry|
  raise "malformed territoryContainment entry #{key.inspect}" unless entry.is_a?(Hash)

  unknown_attrs = entry.keys - %w[_contains _grouping]
  unless unknown_attrs.empty?
    raise "unknown attribute #{unknown_attrs.inspect} on #{key}"
  end

  contains = entry["_contains"]
  unless contains.is_a?(Array) && !contains.empty? &&
         contains.all? { |code| code.is_a?(String) && !code.empty? }
    raise "malformed _contains on #{key}: #{contains.inspect}"
  end

  if key.end_with?(GROUPING_SUFFIX)
    code = key.delete_suffix(GROUPING_SUFFIX)
    raise "duplicate grouping status for #{code}" if grouping_status.key?(code)

    grouping_status[code] = contains
  elsif key.end_with?(DEPRECATED_SUFFIX)
    code = key.delete_suffix(DEPRECATED_SUFFIX)
    raise "duplicate deprecated status for #{code}" if deprecated_status.key?(code)

    deprecated_status[code] = contains
  else
    if entry.key?("_grouping") && entry["_grouping"] != "true"
      raise "unexpected _grouping #{entry["_grouping"].inspect} on #{key}"
    end

    raise "duplicate container #{key}" if main.key?(key)

    main[key] = { "contains" => contains, "is_grouping" => entry["_grouping"] == "true" }
  end
end

# Every status list must name a real container.
(grouping_status.keys + deprecated_status.keys).uniq.each do |code|
  raise "status list for unknown container #{code}" unless main.key?(code)
end

# Every status-grouping child must be one of the grouping containers.
grouping_containers = main.keys.select { |code| main[code]["is_grouping"] }
grouping_status.each_value do |contains|
  contains.each do |code|
    unless grouping_containers.include?(code)
      raise "status-grouping child #{code} is not a grouping container"
    end
  end
end

# The containers map: code → {contains, grouping?, deprecated?, is_grouping?}
# (sorted by code; fields in a fixed order).
containers = main.keys.sort.to_h do |code|
  record = { "contains" => main[code]["contains"] }
  record["grouping"] = grouping_status[code] if grouping_status.key?(code)
  record["deprecated"] = deprecated_status[code] if deprecated_status.key?(code)
  record["is_grouping"] = true if main[code]["is_grouping"]
  [code, record]
end

path = File.expand_path("data/territory-containment.json", Dir.pwd)
File.write(
  path,
  JSON.generate("cldr_release" => CLDR_RELEASE, "containers" => containers) << "\n"
)

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
pkg_manifest["artifacts"]["territory-containment.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

statuses = grouping_status.size + deprecated_status.size
puts "baked territory containment: #{containers.size} containers " \
     "(#{grouping_containers.size} grouping), #{grouping_status.size} grouping " \
     "status lists, #{deprecated_status.size} deprecated status lists " \
     "(CLDR #{CLDR_RELEASE})"
