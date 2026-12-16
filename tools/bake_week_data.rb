# frozen_string_literal: true

# The week-data bake (rhoella/rhoella#190): the CLDR week vocabulary
# from CLDR 49 cldr-core supplemental weekData.json — the first day of
# the week, the minimum days in the first week, the weekend bounds and
# the week-designation preference order. The territory-keyed tables
# (firstDay/minDays/weekendStart/weekendEnd, default 001) are resolved
# per baked locale through the locale's region — its explicit region
# subtag, else the likelySubtags region, else 001 — and the
# language-keyed weekOfPreference through the subtag ladder (locale →
# language → und). Sealed into the global data/week-data.json. OFFLINE
# tooling like bake_cldr.rb: CI never re-bakes; it verifies the seal.
#
#   ruby tools/bake_week_data.rb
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
WEEK_SOURCE = File.join(TREE, "cldr-core", "supplemental", "weekData.json")
LIKELY_SOURCE = File.join(TREE, "cldr-core", "supplemental", "likelySubtags.json")

[WEEK_SOURCE, LIKELY_SOURCE].each do |source|
  raise "missing #{source} — extract the cldr-json zip into the cache" unless File.file?(source)
end

DAYS = %w[sun mon tue wed thu fri sat].freeze
WEEK_DESIGNATIONS = %w[weekOfYear weekOfMonth weekOfDate weekOfInterval].freeze

source = JSON.parse(File.read(WEEK_SOURCE))
week = source.dig("supplemental", "weekData")
raise "missing supplemental.weekData in #{WEEK_SOURCE}" unless week.is_a?(Hash)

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

def day_value(table, name, region)
  day = table[region] || table["001"]
  raise "missing #{name} value for #{region}" unless day

  unless DAYS.include?(day)
    raise "unknown #{name} day #{day.inspect} for #{region}"
  end

  day
end

def min_days_value(table, region)
  count = Integer(table[region] || table["001"])
  raise "minDays #{count} out of range for #{region}" unless (1..7).cover?(count)

  count
end

def week_of_preference(wop, locale)
  language = subtags(locale).first
  ordering = wop[locale] || wop[language] || wop["und"]
  raise "no weekOfPreference for #{locale}" unless ordering

  ordering.each do |designation|
    unless WEEK_DESIGNATIONS.include?(designation)
      raise "unknown week designation #{designation.inspect} for #{locale}"
    end
  end
  ordering
end

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
baked_locales = pkg_manifest["locales"]
raise "no baked locales in data/manifest.json" if baked_locales.empty?

wop = week["weekOfPreference"]
raise "missing weekData.weekOfPreference" unless wop.is_a?(Hash)

locales = baked_locales.to_h do |locale|
  region = region_for(locale, likely)
  record = {
    "cldr_release" => CLDR_RELEASE,
    "locale" => locale,
    "region" => region,
    "first_day" => day_value(week["firstDay"], "firstDay", region),
    "min_days" => min_days_value(week["minDays"], region),
    "weekend_start" => day_value(week["weekendStart"], "weekendStart", region),
    "weekend_end" => day_value(week["weekendEnd"], "weekendEnd", region),
    "week_of_preference" => week_of_preference(wop, locale),
  }
  [locale, record]
end

path = File.expand_path("data/week-data.json", Dir.pwd)
File.write(path, JSON.generate("cldr_release" => CLDR_RELEASE, "locales" => locales) << "\n")

pkg_manifest["artifacts"]["week-data.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked week data: #{locales.size} locales (CLDR #{CLDR_RELEASE})"
