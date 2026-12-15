# frozen_string_literal: true

# The date-intervals bake: per-locale gregorian interval format patterns
# from CLDR 49 cldr-dates-full, sealed into data/date-intervals/<locale>.json
# (rhoella/rhoella#166). OFFLINE tooling like bake_cldr.rb: CI never
# re-bakes; it verifies the seal.
#
#   ruby tools/bake_date_intervals.rb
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
DATES_DIR = File.join(CLDR_CACHE_DIR, "cldr-json-#{CLDR_RELEASE}", "cldr-dates-full", "main")
DATA = File.expand_path("data/date-intervals", Dir.pwd)

raise "missing #{DATES_DIR} — extract the cldr-json zip into the cache" unless File.directory?(DATES_DIR)

def write_sealed(name, payload)
  FileUtils.mkdir_p(DATA)
  path = File.join(DATA, name)
  File.write(path, JSON.generate(payload) << "\n")
  { "sha256" => Digest::SHA256.file(path).hexdigest, "bytes" => File.size(path) }
end

# The locale's dates directory through the subtag ladder.
def source_dir(locale)
  parts = locale.split("-")
  until parts.empty?
    candidate = File.join(DATES_DIR, parts.join("-"))
    return candidate if File.directory?(candidate)

    parts.pop
  end
  nil
end

def gregorian(from_dir)
  file = File.join(from_dir, "ca-gregorian.json")
  return {} unless File.file?(file)

  locale_key = File.basename(from_dir)
  JSON.parse(File.read(file)).dig("main", locale_key, "dates", "calendars", "gregorian") || {}
end

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
baked_locales = pkg_manifest["locales"]
raise "no baked locales in data/manifest.json" if baked_locales.empty?

Dir.glob(File.join(DATA, "*.json")).each { |path| File.delete(path) }

manifest = { "cldr_release" => CLDR_RELEASE, "artifacts" => {} }

baked_locales.each do |locale|
  dir = source_dir(locale)
  raise "no dates data for #{locale} (or its parents)" unless dir

  data = gregorian(dir)

  # The intervalFormats table: intervalFormatFallback ("{0} – {1}") and
  # intervalFormatRanges (the numeric/mixed/non-numeric selection metadata)
  # rise to the artifact's top level; the skeleton-keyed maps stay verbatim
  # — each maps a GREATEST-DIFFERENCE component ("y"/"M"/"d"/"H"/"m"/"a"…)
  # to the pattern for two datetimes differing most significantly in that
  # component. The {0}/{1} placeholders stay the host's to fill (the
  # number-boundary law's sibling, rhoella#36).
  interval_formats = data.dig("dateTimeFormats", "intervalFormats") || {}
  payload = {
    "locale" => locale,
    "inherited_from" => File.basename(dir),
    "fallback" => interval_formats["intervalFormatFallback"],
    "ranges" => interval_formats["intervalFormatRanges"],
    "skeletons" => interval_formats.reject do |key, _|
      key == "intervalFormatFallback" || key == "intervalFormatRanges"
    end,
  }
  manifest["artifacts"]["#{locale}.json"] = write_sealed("#{locale}.json", payload)
end

File.write(File.join(DATA, "manifest.json"), JSON.pretty_generate(manifest) << "\n")

pkg_manifest["artifacts"] = pkg_manifest["artifacts"].reject { |k, _| k.start_with?("date-intervals/") }
pkg_manifest["artifacts"].merge!(manifest["artifacts"].transform_keys { |k| "date-intervals/#{k}" })
pkg_manifest["artifacts"]["date-intervals/manifest.json"] = {
  "sha256" => Digest::SHA256.file(File.join(DATA, "manifest.json")).hexdigest,
  "bytes" => File.size(File.join(DATA, "manifest.json")),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked date intervals: #{baked_locales.size} locales " \
     "(#{manifest['artifacts'].size} sealed artifacts, CLDR #{CLDR_RELEASE})"
