# frozen_string_literal: true

# The character-fallbacks bake (rhoella/rhoella#230): the CLDR character
# fallback data from CLDR 49 cldr-core supplemental
# characterFallbacks.json (`supplemental.characters.character-fallback`)
# — the 169 code points mapped to their ordered substitute strings
# (U+00AD -> "-", U+2019 -> "'", U+2015 -> "—" then "-", U+00A9 -> "(C)",
# U+058F -> "AMD", U+FF9E -> "゛", U+3000 -> two spaces; 179 substitute
# strings in all). Sealed into the global data/character-fallbacks.json.
# OFFLINE tooling like bake_cldr.rb: CI never re-bakes; it verifies the
# seal.
#
#   ruby tools/bake_character_fallbacks.rb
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
SOURCE = File.join(TREE, "cldr-core", "supplemental", "characterFallbacks.json")

raise "missing #{SOURCE} — extract the cldr-json zip into the cache" unless File.file?(SOURCE)

source = JSON.parse(File.read(SOURCE)).dig("supplemental", "characters", "character-fallback")
if source.is_a?(Hash)
  raise "missing supplemental.characters.character-fallback in #{SOURCE}" if source.empty?
else
  raise "missing supplemental.characters.character-fallback in #{SOURCE}"
end

entries = source.keys.sort.to_h do |code|
  raise "malformed code point #{code.inspect}" unless code.match?(/\AU\+[0-9A-F]{4,6}\z/)

  substitutions = source[code]
  unless substitutions.is_a?(Array) && !substitutions.empty?
    raise "malformed substitutes for #{code}: #{substitutions.inspect}"
  end

  substitutes = substitutions.map do |substitution|
    unless substitution.is_a?(Hash) && substitution.keys == ["substitute"] &&
           substitution["substitute"].is_a?(String) && !substitution["substitute"].empty?
      raise "malformed substitute for #{code}: #{substitution.inspect}"
    end

    substitution["substitute"]
  end

  [code, substitutes]
end

path = File.expand_path("data/character-fallbacks.json", Dir.pwd)
File.write(
  path,
  JSON.generate("cldr_release" => CLDR_RELEASE, "fallbacks" => entries) << "\n"
)

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
pkg_manifest["artifacts"]["character-fallbacks.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked character fallbacks: #{entries.size} code points, " \
     "#{entries.values.sum(&:length)} substitute strings (CLDR #{CLDR_RELEASE})"
