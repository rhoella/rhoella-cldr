# frozen_string_literal: true

# The typographic-names bake (rhoella/rhoella#258): the locale's
# typography vocabulary — cldr-misc-full typographic.json's
# typographicNames: axisNames (ital, opsz, slnt, wdth, wght),
# styleNames (ital-subtype-1, opsz-subtype-12, …) and featureNames
# (afrc, cpsp, dlig, frac, …) — sealed into the global
# data/typographic-names.json for the baked locales through the subtag
# ladder. The three maps are snake_cased; the OPEN-TYPE CODE keys
# inside them stay verbatim bytes. OFFLINE tooling like bake_cldr.rb:
# CI never re-bakes; it verifies the seal.
#
#   ruby tools/bake_typographic_names.rb
#
# After EVERY bake: ruby tools/bake_delta.rb [previous-tag] — the
# machine-readable delta vs the previous release; CI fails when the
# committed delta.json is stale.

require "digest"
require "json"
require_relative "cache_dir"

CLDR_RELEASE = ENV.fetch("CLDR_RELEASE", "49.0.0")
CLDR_CACHE_DIR = RhoellaCache.subdir("cldr", env_var: "CLDR_CACHE", legacy_dir: ".cldr-cache")
MISC_DIR = File.join(CLDR_CACHE_DIR, "cldr-json-#{CLDR_RELEASE}", "cldr-misc-full", "main")

raise "missing #{MISC_DIR} — extract the cldr-json zip into the cache" unless File.directory?(MISC_DIR)

def source_file(locale, file)
  parts = locale.split("-")
  until parts.empty?
    candidate = File.join(MISC_DIR, parts.join("-"), file)
    return candidate if File.file?(candidate)

    parts.pop
  end
  nil
end

def main_record(path)
  data = JSON.parse(File.read(path))
  language = data["main"].keys.first
  data["main"][language]
end

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
baked_locales = pkg_manifest["locales"]
raise "no baked locales in data/manifest.json" if baked_locales.empty?

locales = baked_locales.to_h do |locale|
  path = source_file(locale, "typographic.json")
  raise "no typographic data for #{locale} (or its parents)" unless path

  names = main_record(path)["typographicNames"]
  raise "no typographic names for #{locale}" unless names

  [locale, {
    "axis_names" => names["axisNames"] || {},
    "style_names" => names["styleNames"] || {},
    "feature_names" => names["featureNames"] || {},
  }]
end

path = File.expand_path("data/typographic-names.json", Dir.pwd)
File.write(path, JSON.generate("cldr_release" => CLDR_RELEASE, "locales" => locales) << "\n")

pkg_manifest["artifacts"]["typographic-names.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked typographic names: #{locales.size} locales (CLDR #{CLDR_RELEASE})"
