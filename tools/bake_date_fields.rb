# frozen_string_literal: true

# The date-fields bake: per-locale relative-date vocabulary from CLDR 49
# cldr-dates-full, sealed into data/date-fields/<locale>.json. OFFLINE
# tooling like bake_cldr.rb: CI never re-bakes; it verifies the seal.
#
#   ruby tools/bake_date_fields.rb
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
DATA = File.expand_path("data/date-fields", Dir.pwd)

raise "missing #{DATES_DIR} — extract the cldr-json zip into the cache" unless File.directory?(DATES_DIR)

# The kept fields: the base set a relative-date formatter consumes (the
# width variants — day-short, day-narrow — and the weekday-name and
# zone entries stay out; widen by editing this list and re-baking).
KEPT_FIELDS = %w[year quarter month week day weekday hour minute second].freeze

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

def source_fields(from_dir)
  file = File.join(from_dir, "dateFields.json")
  return {} unless File.file?(file)

  locale_key = File.basename(from_dir)
  JSON.parse(File.read(file)).dig("main", locale_key, "dates", "fields") || {}
end

# One field's entry: the display name, the exact relatives (the offsets
# CLDR carries — fr goes out to ±2), and the future/past pattern maps
# composed as-is (the {0} stays the host's to fill — the number-boundary
# law's sibling).
def bake_field(value)
  relatives = value.filter_map do |key, text|
    offset = key[/\Arelative-type-(-?\d+)\z/, 1]
    [offset, text] if offset
  end.to_h

  relative_time = {}
  value.each do |key, table|
    direction = key[/\ArelativeTime-type-(future|past)\z/, 1]
    next unless direction

    patterns = table.filter_map do |count_key, text|
      category = count_key[/\ArelativeTimePattern-count-(\w+)\z/, 1]
      [category, text] if category
    end.to_h
    relative_time[direction] = patterns
  end

  entry = {}
  entry["displayName"] = value["displayName"] if value["displayName"]
  entry["relative"] = relatives unless relatives.empty?
  entry["relativeTime"] = relative_time unless relative_time.empty?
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
  raise "no date-fields data for #{locale} (or its parents)" unless dir

  fields = source_fields(dir)
  kept = KEPT_FIELDS.to_h do |field|
    [field, bake_field(fields[field] || {})]
  end

  payload = {
    "locale" => locale,
    "inherited_from" => File.basename(dir),
    "fields" => kept
  }
  manifest["artifacts"]["#{locale}.json"] = write_sealed("#{locale}.json", payload)
end

File.write(File.join(DATA, "manifest.json"), JSON.pretty_generate(manifest) << "\n")

pkg_manifest["artifacts"] = pkg_manifest["artifacts"].reject { |k, _| k.start_with?("date-fields/") }
pkg_manifest["artifacts"].merge!(manifest["artifacts"].transform_keys { |k| "date-fields/#{k}" })
pkg_manifest["artifacts"]["date-fields/manifest.json"] = {
  "sha256" => Digest::SHA256.file(File.join(DATA, "manifest.json")).hexdigest,
  "bytes" => File.size(File.join(DATA, "manifest.json")),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked date fields: #{baked_locales.size} locales " \
     "(#{manifest['artifacts'].size} sealed artifacts, CLDR #{CLDR_RELEASE})"
