# frozen_string_literal: true

# The currencies bake: per-locale currency display names, symbols and
# pluralized currency patterns from CLDR 49 cldr-numbers-full, sealed
# into data/currencies/<locale>.json. OFFLINE tooling like
# bake_cldr.rb: CI never re-bakes; it verifies the seal.
#
#   ruby tools/bake_currencies.rb
#
# After EVERY bake: ruby tools/bake_delta.rb [previous-tag] — the
# machine-readable delta vs the previous release; CI fails when the
# committed delta.json is stale.

require "digest"
require "fileutils"
require "json"
require_relative "cache_dir"

CLDR_RELEASE = ENV.fetch("CLDR_RELEASE", "49.0.0")
CLDR_CACHE_DIR = RhoellaCache.subdir("cldr", env_var: "CLDR_CACHE", legacy_dir: ".cldr-cache")
CURRENCIES_DIR = File.join(CLDR_CACHE_DIR, "cldr-json-#{CLDR_RELEASE}", "cldr-numbers-full", "main")
DATA = File.expand_path("data/currencies", Dir.pwd)

raise "missing #{CURRENCIES_DIR} — extract the cldr-json zip into the cache" unless File.directory?(CURRENCIES_DIR)

def write_sealed(name, payload)
  FileUtils.mkdir_p(DATA)
  path = File.join(DATA, name)
  File.write(path, JSON.generate(payload) << "\n")
  { "sha256" => Digest::SHA256.file(path).hexdigest, "bytes" => File.size(path) }
end

# The locale's numbers directory through the subtag ladder.
def source_dir(locale)
  parts = locale.split("-")
  until parts.empty?
    candidate = File.join(CURRENCIES_DIR, parts.join("-"))
    return candidate if File.directory?(candidate)

    parts.pop
  end
  nil
end

def source_currencies(from_dir)
  file = File.join(from_dir, "currencies.json")
  return {} unless File.file?(file)

  locale_key = File.basename(from_dir)
  JSON.parse(File.read(file)).dig("main", locale_key, "numbers", "currencies") || {}
end

# One currency entry: the display name, the symbols, and the
# per-plural-category amount patterns composed as "{0} <name>" — the
# universal long-name composition (the count variants exist for it;
# the {0} stays the host's to fill, the plurimath boundary).
def bake_currency(value)
  patterns = {}
  value.each do |field, text|
    category = field[/\AdisplayName-count-(.+)\z/, 1]
    patterns[category] = "{0} #{text}" if category
  end

  entry = { "name" => value["displayName"], "patterns" => patterns }
  entry["symbol"] = value["symbol"] if value["symbol"]
  entry["narrow"] = value["symbol-alt-narrow"] if value["symbol-alt-narrow"]
  entry
end

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
baked_locales = pkg_manifest["locales"]
raise "no baked locales in data/manifest.json" if baked_locales.empty?

Dir.glob(File.join(DATA, "*.json")).each { |path| File.delete(path) }

manifest = { "cldr_release" => CLDR_RELEASE, "artifacts" => {} }

baked_locales.each do |locale|
  dir = source_dir(locale)
  raise "no currencies data for #{locale} (or its parents)" unless dir

  currencies = source_currencies(dir).to_h do |code, value|
    [code, bake_currency(value)]
  end

  payload = {
    "locale" => locale,
    "inherited_from" => File.basename(dir),
    "currencies" => currencies
  }
  manifest["artifacts"]["#{locale}.json"] = write_sealed("#{locale}.json", payload)
end

File.write(File.join(DATA, "manifest.json"), JSON.pretty_generate(manifest) << "\n")

pkg_manifest["artifacts"] = pkg_manifest["artifacts"].reject { |k, _| k.start_with?("currencies/") }
pkg_manifest["artifacts"].merge!(manifest["artifacts"].transform_keys { |k| "currencies/#{k}" })
pkg_manifest["artifacts"]["currencies/manifest.json"] = {
  "sha256" => Digest::SHA256.file(File.join(DATA, "manifest.json")).hexdigest,
  "bytes" => File.size(File.join(DATA, "manifest.json")),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked currencies: #{baked_locales.size} locales " \
     "(#{manifest['artifacts'].size} sealed artifacts, CLDR #{CLDR_RELEASE})"
