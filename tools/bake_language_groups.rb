# frozen_string_literal: true

# The language-groups bake (rhoella/rhoella#495, rhoella/rhoella-cldr#191):
# the CLDR 49.1 language groups from cldr-core supplemental
# languageGroups.json — the 116 group records (aav → bbh bru brv …;
# gem → …, …) with their member language codes (6,278 distinct languages,
# 6,292 memberships), plus the reverse index language -> groups. Sealed
# into the global data/language-groups.json.
# OFFLINE tooling like bake_cldr.rb: CI never re-bakes; it verifies the
# seal.
#
#   ruby tools/bake_language_groups.rb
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
SOURCE = File.join(TREE, "cldr-core", "supplemental", "languageGroups.json")

raise "missing #{SOURCE} — extract the cldr-json zip into the cache" unless File.file?(SOURCE)

source = JSON.parse(File.read(SOURCE)).dig("supplemental", "languageGroups")
raise "missing supplemental.languageGroups in #{SOURCE}" unless source.is_a?(Hash) && !source.empty?

groups = source.keys.sort.to_h do |group|
  members = source[group]
  raise "malformed languageGroups value #{members.inspect} for #{group}" unless members.is_a?(String) && !members.strip.empty?

  langs = members.split
  unless langs.all? { |l| l.is_a?(String) && l.match?(/\A[A-Za-z0-9-]+\z/) }
    raise "malformed member code in group #{group}: #{langs.inspect}"
  end
  raise "duplicate language in group #{group}" unless langs.uniq.size == langs.size

  [group, langs.sort]
end

# the reverse index: language -> its groups (sorted)
reverse = {}
groups.each do |group, langs|
  langs.each { |lang| (reverse[lang] ||= []) << group }
end
by_language = reverse.keys.sort.to_h { |lang| [lang, reverse[lang].sort] }

memberships = groups.values.sum(&:size)
raise "group count #{groups.size} != pinned 116" unless groups.size == 116
raise "language membership count #{memberships} != pinned 6292" unless memberships == 6292
raise "distinct language count #{by_language.size} != pinned 6278" unless by_language.size == 6278

# spot pins
raise "gem group changed" unless groups["gem"] == %w[gme gmq gmw]
raise "en groups changed" unless by_language["en"] == ["gmw"]
raise "aav group changed" unless groups["aav"].include?("bbh") && groups["aav"].size == 23

path = File.expand_path("data/language-groups.json", Dir.pwd)
File.write(
  path,
  JSON.generate("cldr_release" => CLDR_RELEASE, "groups" => groups, "by_language" => by_language) << "\n"
)

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
pkg_manifest["artifacts"]["language-groups.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked language groups: #{groups.size} groups, #{by_language.size} distinct member codes " \
     "(#{memberships} memberships; CLDR #{CLDR_RELEASE}), #{File.size(path)} bytes"
