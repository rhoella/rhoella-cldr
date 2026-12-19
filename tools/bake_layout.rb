# frozen_string_literal: true

# The locale-layout bake (rhoella/rhoella#259): the locale's text
# direction facts — cldr-misc-full layout.json's
# orientation.characterOrder (left-to-right / right-to-left) and
# orientation.lineOrder (top-to-bottom) — sealed into the global
# data/layout.json for the baked locales, resolved through the subtag
# ladder (en-US has no own file; its parent en does). OFFLINE tooling
# like bake_cldr.rb: CI never re-bakes; it verifies the seal.
#
#   ruby tools/bake_layout.rb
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

# The locale's cldr-misc source file through the subtag ladder.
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
  path = source_file(locale, "layout.json")
  raise "no layout data for #{locale} (or its parents)" unless path

  orientation = main_record(path).dig("layout", "orientation")
  raise "no layout orientation for #{locale}" unless orientation

  [locale, {
    "character_order" => orientation["characterOrder"],
    "line_order" => orientation["lineOrder"],
  }]
end

path = File.expand_path("data/layout.json", Dir.pwd)
File.write(path, JSON.generate("cldr_release" => CLDR_RELEASE, "locales" => locales) << "\n")

pkg_manifest["artifacts"]["layout.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked locale layout: #{locales.size} locales (CLDR #{CLDR_RELEASE})"
