# frozen_string_literal: true

# The subdivision-names bake (rhoella/rhoella#435): the CLDR subdivision
# display names from CLDR 49 cldr-subdivisions-full (subdivisions/
# <locale>/<locale with underscores>.json → subdivisions.
# localeDisplayNames.subdivisions). English carries the full table
# (5,425 names: ad02 "Canillo", gbeng "England", ...); the other
# locales the localized entries they define. Sealed into the global
# data/subdivision-names.json. OFFLINE tooling like bake_cldr.rb: CI
# never re-bakes; it verifies the seal.
#
#   ruby tools/bake_subdivision_names.rb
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
SUB_ROOT = File.join(TREE, "cldr-subdivisions-full", "subdivisions")

raise "missing #{SUB_ROOT} — extract the cldr-json zip into the cache" unless File.directory?(SUB_ROOT)

# The locale's subdivisions file through the subtag ladder (en-US -> en;
# zh-Hant-TW -> zh-Hant -> zh): the package keys a directory by the
# hyphenated locale id and its file by the underscored one.
def subdivision_names(locale)
  parts = locale.split("-")
  until parts.empty?
    candidate = parts.join("-")
    path = File.join(SUB_ROOT, candidate, "#{candidate.tr('-', '_')}.json")
    if File.file?(path)
      data = JSON.parse(File.read(path)).dig("subdivisions", "localeDisplayNames", "subdivisions")
      return [candidate, data] if data.is_a?(Hash)
    end
    parts.pop
  end
  nil
end

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
baked_locales = pkg_manifest["locales"]
raise "no baked locales in data/manifest.json" if baked_locales.empty?

locales = {}
baked_locales.each do |locale|
  found, names = subdivision_names(locale)
  next unless found # the package carries no subdivision names for this locale

  record = {
    "cldr_release" => CLDR_RELEASE,
    "locale" => locale,
    "inherited_from" => found,
    "names" => names,
  }
  locales[locale] = record
end

path = File.expand_path("data/subdivision-names.json", Dir.pwd)
File.write(path, JSON.generate("cldr_release" => CLDR_RELEASE, "locales" => locales) << "\n")

pkg_manifest["artifacts"]["subdivision-names.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked subdivision names: #{locales.size} locales " \
     "(#{locales.values.sum { |r| r['names'].size }} entries, CLDR #{CLDR_RELEASE})"
