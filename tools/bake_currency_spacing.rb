# frozen_string_literal: true

# The currency-spacing bake (rhoella/rhoella#260): the per-locale
# currencySpacing rules — cldr-numbers-full numbers.json's
# currencyFormats-numberSystem-latn.currencySpacing (beforeCurrency /
# afterCurrency, each with currencyMatch, surroundingMatch and
# insertBetween) — sealed into the global data/currency-spacing.json
# for the baked locales through the subtag ladder, snake_cased.
# OFFLINE tooling like bake_cldr.rb: CI never re-bakes; it verifies the
# seal.
#
#   ruby tools/bake_currency_spacing.rb
#
# After EVERY bake: ruby tools/bake_delta.rb [previous-tag] — the
# machine-readable delta vs the previous release; CI fails when the
# committed delta.json is stale.

require "digest"
require "json"
require_relative "cache_dir"

CLDR_RELEASE = ENV.fetch("CLDR_RELEASE", "49.0.0")
CLDR_CACHE_DIR = RhoellaCache.subdir("cldr", env_var: "CLDR_CACHE", legacy_dir: ".cldr-cache")
NUMBERS_DIR = File.join(CLDR_CACHE_DIR, "cldr-json-#{CLDR_RELEASE}", "cldr-numbers-full", "main")

raise "missing #{NUMBERS_DIR} — extract the cldr-json zip into the cache" unless File.directory?(NUMBERS_DIR)

def source_file(locale)
  parts = locale.split("-")
  until parts.empty?
    candidate = File.join(NUMBERS_DIR, parts.join("-"), "numbers.json")
    return candidate if File.file?(candidate)

    parts.pop
  end
  nil
end

def numbers_record(path)
  data = JSON.parse(File.read(path))
  language = data["main"].keys.first
  data["main"][language]["numbers"]
end

def spacing_side(raw)
  raise "missing currencySpacing side" unless raw

  {
    "currency_match" => raw["currencyMatch"],
    "surrounding_match" => raw["surroundingMatch"],
    "insert_between" => raw["insertBetween"],
  }
end

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
baked_locales = pkg_manifest["locales"]
raise "no baked locales in data/manifest.json" if baked_locales.empty?

locales = baked_locales.to_h do |locale|
  path = source_file(locale)
  raise "no numbers data for #{locale} (or its parents)" unless path

  numbers = numbers_record(path)
  spacing = numbers.dig("currencyFormats-numberSystem-latn", "currencySpacing")
  raise "no currencySpacing for #{locale}" unless spacing

  [locale, {
    "before_currency" => spacing_side(spacing["beforeCurrency"]),
    "after_currency" => spacing_side(spacing["afterCurrency"]),
  }]
end

path = File.expand_path("data/currency-spacing.json", Dir.pwd)
File.write(path, JSON.generate("cldr_release" => CLDR_RELEASE, "locales" => locales) << "\n")

pkg_manifest["artifacts"]["currency-spacing.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked currency spacing: #{locales.size} locales (CLDR #{CLDR_RELEASE})"
