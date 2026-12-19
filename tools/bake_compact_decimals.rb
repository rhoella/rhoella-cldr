# frozen_string_literal: true

# The compact-decimal bake (rhoella/rhoella#254): the CLDR compact
# decimal patterns — cldr-numbers-full numbers.json's
# decimalFormats-numberSystem-latn short/long magnitude maps
# ("1000-count-one" -> "0K", "1000-count-other" -> "0 thousand") — sealed
# into the global data/compact-decimals.json for the baked locales
# through the subtag ladder. Keys become {style => {magnitude =>
# {count => pattern}}}; the count keys stay CLDR's own (plural
# categories, plus the literal "1" exception — fr long 1000 -> "mille").
# OFFLINE tooling like bake_cldr.rb: CI never re-bakes; it verifies the
# seal.
#
#   ruby tools/bake_compact_decimals.rb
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

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
baked_locales = pkg_manifest["locales"]
raise "no baked locales in data/manifest.json" if baked_locales.empty?

locales = baked_locales.to_h do |locale|
  path = source_file(locale)
  raise "no numbers data for #{locale} (or its parents)" unless path

  numbers = numbers_record(path)
  formats = numbers["decimalFormats-numberSystem-latn"]
  raise "no decimalFormats for #{locale}" unless formats

  record = %w[short long].to_h do |style|
    raw = formats.dig(style, "decimalFormat") || {}
    by_magnitude = {}
    raw.each do |key, pattern|
      magnitude, category = key.split("-count-", 2)
      raise "malformed compact decimal key #{key.inspect} for #{locale}" unless magnitude && category

      (by_magnitude[magnitude] ||= {})[category] = pattern
    end
    sorted = by_magnitude.sort_by { |magnitude, _| magnitude.to_i }.to_h do |magnitude, categories|
      [magnitude, categories.sort.to_h]
    end
    [style, sorted]
  end
  raise "no compact decimal patterns for #{locale}" if record.values.all?(&:empty?)

  [locale, record]
end

path = File.expand_path("data/compact-decimals.json", Dir.pwd)
File.write(path, JSON.generate("cldr_release" => CLDR_RELEASE, "locales" => locales) << "\n")

pkg_manifest["artifacts"]["compact-decimals.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked compact decimals: #{locales.size} locales (CLDR #{CLDR_RELEASE})"
