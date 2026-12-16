# frozen_string_literal: true

# The plural-ranges bake (rhoella/rhoella#187): the CLDR plural-range
# vocabulary from CLDR 49 cldr-core supplemental pluralRanges.json —
# the TR35 table mapping a <start, end> plural-category pair to the
# category of the range ("1–2 days" vs "1–5 days" vs "3–5 days"). The
# CLDR keys `pluralRange-start-X-end-Y` fold to `X+Y`; the 92
# language-level locales are baked as-is. Sealed into the global
# data/plural-ranges.json. OFFLINE tooling like bake_cldr.rb: CI never
# re-bakes; it verifies the seal.
#
#   ruby tools/bake_plural_ranges.rb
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
SOURCE = File.join(TREE, "cldr-core", "supplemental", "pluralRanges.json")

raise "missing #{SOURCE} — extract the cldr-json zip into the cache" unless File.file?(SOURCE)

CATEGORIES = %w[zero one two few many other].freeze
PAIR_KEY = /\ApluralRange-start-([a-z]+)-end-([a-z]+)\z/

def bake_table(raw, locale)
  raw.to_h do |key, result|
    match = PAIR_KEY.match(key)
    raise "unexpected pluralRanges key #{key.inspect} for #{locale}" unless match

    start, finish = match[1], match[2]
    [start, finish, result].each do |category|
      unless CATEGORIES.include?(category)
        raise "unknown plural category #{category.inspect} in #{locale} #{key.inspect}"
      end
    end

    ["#{start}+#{finish}", result]
  end.sort.to_h
end

source = JSON.parse(File.read(SOURCE))
plurals = source.dig("supplemental", "plurals")
raise "missing supplemental.plurals in #{SOURCE}" unless plurals.is_a?(Hash) && !plurals.empty?

locales = plurals.keys.sort.to_h do |locale|
  [locale, bake_table(plurals[locale], locale)]
end

path = File.expand_path("data/plural-ranges.json", Dir.pwd)
File.write(path, JSON.generate("cldr_release" => CLDR_RELEASE, "locales" => locales) << "\n")

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
pkg_manifest["artifacts"]["plural-ranges.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

pairs = locales.values.sum(&:size)
puts "baked plural ranges: #{locales.size} locales, #{pairs} pairs " \
     "(CLDR #{CLDR_RELEASE})"
