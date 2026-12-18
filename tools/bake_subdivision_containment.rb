# frozen_string_literal: true

# The subdivision-containment bake (rhoella/rhoella#227): the CLDR
# subdivision containment hierarchy from CLDR 49 cldr-core supplemental
# subdivisionContainment.json — the 413 container records (200 upper-case
# region codes and 213 lower-case subdivision containers): each maps to
# its contained subdivision codes — 5,046 subdivisions in all, each in
# exactly one container (AZ → aznx; aznx → azbab azcul azkan aznv azord
# azsad azsah azsar; BD → bda … bdh → bd01 …). Sealed into the global
# data/subdivision-containment.json.
# OFFLINE tooling like bake_cldr.rb: CI never re-bakes; it verifies the
# seal.
#
#   ruby tools/bake_subdivision_containment.rb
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
SOURCE = File.join(TREE, "cldr-core", "supplemental", "subdivisionContainment.json")

raise "missing #{SOURCE} — extract the cldr-json zip into the cache" unless File.file?(SOURCE)

source = JSON.parse(File.read(SOURCE)).dig("supplemental", "subdivisionContainment")
raise "missing supplemental.subdivisionContainment in #{SOURCE}" unless source.is_a?(Hash) && !source.empty?

seen = {}
containers = source.keys.sort.to_h do |code|
  entry = source[code]
  raise "malformed subdivisionContainment entry #{code.inspect}" unless entry.is_a?(Hash)

  unknown_attrs = entry.keys - %w[_contains]
  raise "unknown attribute #{unknown_attrs.inspect} on #{code}" unless unknown_attrs.empty?

  contains = entry["_contains"]
  unless contains.is_a?(Array) && !contains.empty? &&
         contains.all? { |sub| sub.is_a?(String) && !sub.empty? }
    raise "malformed _contains on #{code}: #{contains.inspect}"
  end

  contains.each do |sub|
    raise "duplicate subdivision #{sub} (#{seen[sub]} and #{code})" if seen.key?(sub)

    seen[sub] = code
  end

  [code, contains]
end

path = File.expand_path("data/subdivision-containment.json", Dir.pwd)
File.write(
  path,
  JSON.generate("cldr_release" => CLDR_RELEASE, "containers" => containers) << "\n"
)

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
pkg_manifest["artifacts"]["subdivision-containment.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked subdivision containment: #{containers.size} containers, " \
     "#{seen.size} subdivisions (CLDR #{CLDR_RELEASE})"
