# frozen_string_literal: true

# The character-labels bake (rhoella/rhoella#257): the locale's
# character names — cldr-misc-full characterLabels.json's
# characterLabels + characterLabelPatterns maps ("{0} — all",
# "{0} stroke"/"{0} strokes", "category-list") — sealed into the
# global data/character-labels.json for the baked locales through the
# subtag ladder. Keys are snake_case (CLDR's hyphen/camel spellings
# normalized); values stay the CLDR bytes. OFFLINE tooling like
# bake_cldr.rb: CI never re-bakes; it verifies the seal.
#
#   ruby tools/bake_character_labels.rb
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

def snake_key(key)
  key.gsub(/([a-z0-9])([A-Z])/, '\1_\2').tr("-", "_").downcase
end

def snake_map(map)
  (map || {}).to_h { |key, value| [snake_key(key), value] }
end

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
baked_locales = pkg_manifest["locales"]
raise "no baked locales in data/manifest.json" if baked_locales.empty?

locales = baked_locales.to_h do |locale|
  path = source_file(locale, "characterLabels.json")
  raise "no character labels data for #{locale} (or its parents)" unless path

  record = main_record(path)
  labels = snake_map(record["characterLabels"])
  patterns = snake_map(record["characterLabelPatterns"])
  raise "no character labels for #{locale}" if labels.empty?

  [locale, { "labels" => labels, "patterns" => patterns }]
end

path = File.expand_path("data/character-labels.json", Dir.pwd)
File.write(path, JSON.generate("cldr_release" => CLDR_RELEASE, "locales" => locales) << "\n")

pkg_manifest["artifacts"]["character-labels.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked character labels: #{locales.size} locales (CLDR #{CLDR_RELEASE})"
