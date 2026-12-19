# frozen_string_literal: true

# The numbering-system-symbols bake (rhoella/rhoella#262): the per-locale,
# per-numbering-system symbol + standard-pattern records — every
# symbols-numberSystem-<ns> family numbers.json carries (latn, plus arab,
# beng, deva, hanidec, … where CLDR gives them), each in the
# number-symbols.json record shape (the five symbols + the decimal,
# percent and currency standard patterns) — sealed into the global
# data/numbering-system-symbols.json through the subtag ladder. OFFLINE
# tooling like bake_cldr.rb: CI never re-bakes; it verifies the seal.
#
#   ruby tools/bake_numbering_system_symbols.rb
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

SYMBOLS = %w[decimal group plusSign minusSign percentSign].freeze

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
  systems = numbers.keys.filter_map { |key| key[/\Asymbols-numberSystem-(.+)\z/, 1] }.sort
  raise "no numbering-system symbols for #{locale}" if systems.empty?

  records = systems.to_h do |system|
    symbols = numbers["symbols-numberSystem-#{system}"]
    raise "missing symbols for #{locale}/#{system}" unless symbols

    [system, {
      "symbols" => symbols.slice(*SYMBOLS),
      "decimal_pattern" => numbers.dig("decimalFormats-numberSystem-#{system}", "standard"),
      "percent_pattern" => numbers.dig("percentFormats-numberSystem-#{system}", "standard"),
      "currency_pattern" => numbers.dig("currencyFormats-numberSystem-#{system}", "standard"),
    }]
  end
  [locale, records]
end

path = File.expand_path("data/numbering-system-symbols.json", Dir.pwd)
File.write(path, JSON.generate("cldr_release" => CLDR_RELEASE, "locales" => locales) << "\n")

pkg_manifest["artifacts"]["numbering-system-symbols.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

systems_total = locales.values.sum(&:size)
puts "baked numbering-system symbols: #{locales.size} locales " \
     "(#{systems_total} system records, CLDR #{CLDR_RELEASE})"
