# frozen_string_literal: true

# The calendar-preferences bake (rhoella/rhoella#196): the CLDR
# calendarPreferenceData from CLDR 49 cldr-core supplemental
# calendarPreferenceData.json — the territory-keyed ordered list of
# commonly used calendars (default 001) resolved per baked locale
# through the locale's region (explicit region subtag, else the
# likelySubtags region, else 001). Sealed into the global
# data/calendar-preferences.json. OFFLINE tooling like bake_cldr.rb: CI
# never re-bakes; it verifies the seal.
#
#   ruby tools/bake_calendar_preferences.rb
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
SOURCE = File.join(TREE, "cldr-core", "supplemental", "calendarPreferenceData.json")
LIKELY_SOURCE = File.join(TREE, "cldr-core", "supplemental", "likelySubtags.json")

[SOURCE, LIKELY_SOURCE].each do |file|
  raise "missing #{file} — extract the cldr-json zip into the cache" unless File.file?(file)
end

# The seventeen baked CLDR calendars (the CALENDAR_SOURCES key set in
# bake_cldr.rb): every name in the preference table must be one of them.
CALENDARS = %w[
  gregorian buddhist chinese coptic dangi ethiopic ethiopic-amete-alem
  hebrew indian islamic islamic-civil islamic-rgsa islamic-tbla
  islamic-umalqura japanese persian roc
].freeze

source = JSON.parse(File.read(SOURCE))
table = source.dig("supplemental", "calendarPreferenceData")
raise "missing supplemental.calendarPreferenceData in #{SOURCE}" unless table.is_a?(Hash)

likely = JSON.parse(File.read(LIKELY_SOURCE)).dig("supplemental", "likelySubtags")
raise "missing supplemental.likelySubtags in #{LIKELY_SOURCE}" unless likely.is_a?(Hash)

# The locale's subtag parse: language, script (4 alpha), region (2 alpha
# or 3 digit).
def subtags(locale)
  parts = locale.split("-")
  language = parts.first
  script = parts[1..].find { |part| part.size == 4 && part.match?(/\A[A-Za-z]+\z/) }
  region = parts[1..].find do |part|
    (part.size == 2 && part.match?(/\A[A-Za-z]+\z/)) || part.match?(/\A\d{3}\z/)
  end
  [language, script, region]
end

# The locale's region: the explicit region subtag when present, else the
# likelySubtags region (language-script, then language), else 001.
def region_for(locale, likely)
  language, script, region = subtags(locale)
  return region if region

  candidates = script ? ["#{language}-#{script}", language] : [language]
  resolved = candidates.filter_map { |key| likely[key] }.first
  return "001" unless resolved

  subtags(resolved)[2] || "001"
end

def calendar_list(table, region)
  list = table[region] || table["001"]
  raise "missing calendarPreferenceData for #{region}" unless list.is_a?(Array) && !list.empty?

  list.each do |name|
    unless CALENDARS.include?(name)
      raise "unknown calendar #{name.inspect} in calendarPreferenceData for #{region}"
    end
  end
  list
end

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
baked_locales = pkg_manifest["locales"]
raise "no baked locales in data/manifest.json" if baked_locales.empty?

locales = baked_locales.to_h do |locale|
  [locale, calendar_list(table, region_for(locale, likely))]
end

path = File.expand_path("data/calendar-preferences.json", Dir.pwd)
File.write(path, JSON.generate("cldr_release" => CLDR_RELEASE, "locales" => locales) << "\n")

pkg_manifest["artifacts"]["calendar-preferences.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked calendar preferences: #{locales.size} locales (CLDR #{CLDR_RELEASE})"
