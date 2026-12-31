# frozen_string_literal: true

# The date-formats bake: per-locale gregorian date/time format patterns
# from CLDR 49 cldr-dates-full, sealed into data/date-formats/<locale>.json:
# the twelve standard formats, the availableFormats skeleton map, and the
# CLDR 49 date/time additions (rhoella/rhoella-cldr#176) — the ordinal-day
# patterns (day_of_months; CLDR Technical Preview), the appendItems glue
# map (append_items), the numeric date/time separators
# (numeric_separators; CLDR Technical Preview) and the
# placeholderBoundarySpacing records (placeholder_boundary_spacing, from
# cldr-misc-full characters.json). OFFLINE tooling like bake_cldr.rb: CI
# never re-bakes; it verifies the seal.
#
#   ruby tools/bake_date_formats.rb
#
# After EVERY bake: ruby tools/bake_delta.rb [previous-tag] — the
# machine-readable delta vs the previous release; CI fails when the
# committed delta.json is stale.

require "digest"
require "fileutils"
require "json"
require_relative "cache_dir"

CLDR_RELEASE = ENV.fetch("CLDR_RELEASE", "49.1.0")
CLDR_CACHE_DIR = RhoellaCache.subdir("cldr", env_var: "CLDR_CACHE", legacy_dir: ".cldr-cache")
DATES_DIR = File.join(CLDR_CACHE_DIR, "cldr-json-#{CLDR_RELEASE}", "cldr-dates-full", "main")
MISC_DIR = File.join(CLDR_CACHE_DIR, "cldr-json-#{CLDR_RELEASE}", "cldr-misc-full", "main")
DATA = File.expand_path("data/date-formats", Dir.pwd)

raise "missing #{DATES_DIR} — extract the cldr-json zip into the cache" unless File.directory?(DATES_DIR)
raise "missing #{MISC_DIR} — extract the cldr-json zip into the cache" unless File.directory?(MISC_DIR)

FORMAT_WIDTHS = %w[full long medium short].freeze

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

# The locale's cldr-misc directory (characters.json: the CLDR 49
# placeholderBoundarySpacing records) through the subtag ladder.
def misc_dir(locale)
  parts = locale.split("-")
  until parts.empty?
    candidate = File.join(MISC_DIR, parts.join("-"))
    return candidate if File.directory?(candidate)

    parts.pop
  end
  nil
end

# The CLDR 49 placeholderBoundarySpacing records from the locale's
# cldr-misc characters.json: the JSON flattens the XML element's type
# and scopes into one key, "<scopes>-type-<type>" (for the one CLDR 49
# record: "datetime-type-digit-digit" = " " — the digit-digit spacing
# for datetime patterns, CLDR's answer to digit merges like GMT-817).
def placeholder_boundary_spacing(locale)
  dir = misc_dir(locale)
  return [] unless dir

  file = File.join(dir, "characters.json")
  return [] unless File.file?(file)

  chars = JSON.parse(File.read(file)).dig("main", File.basename(dir), "characters") || {}
  chars.filter_map do |key, value|
    m = /\A(.+)-type-(.+)\z/.match(key)
    next unless m && value.is_a?(String)

    { "scopes" => m[1], "type" => m[2], "spacing" => value }
  end.sort_by { |r| [r["scopes"], r["type"]] }
end

# The CLDR 49 ordinal-day patterns (dayOfMonths): the format container
# with its width → plural-category → pattern maps, verbatim (the key
# names normalized: stand-alone → stand_alone). CLDR Technical Preview.
def day_of_months(data)
  dom = data["dayOfMonths"]
  return nil unless dom.is_a?(Hash) && !dom.empty?

  out = {}
  %w[format stand-alone standAlone].each do |source_key|
    container = dom[source_key]
    next unless container.is_a?(Hash) && !container.empty?

    key = source_key == "format" ? "format" : "stand_alone"
    out[key] = container.transform_values { |widths| widths.is_a?(Hash) ? widths : {} }
  end
  out.empty? ? nil : out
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

  # The twelve standard patterns: date / time / datetime × the four
  # widths. A datetime pattern composes the date and time patterns
  # through {1} (date) and {0} (time) — the {0}/{1} stay the host's to
  # fill (the number-boundary law's sibling, rhoella#36).
  formats = {
    "date" => data.dig("dateFormats")&.slice(*FORMAT_WIDTHS) || {},
    "time" => data.dig("timeFormats")&.slice(*FORMAT_WIDTHS) || {},
    "datetime" => data.dig("dateTimeFormats")&.slice(*FORMAT_WIDTHS) || {},
  }

  # The availableFormats skeleton map ("yMd" → "M/d/y"): ICU's skeleton
  # API surface — a host picks a skeleton and renders the pattern.
  skeletons = data.dig("dateTimeFormats", "availableFormats") || {}

  payload = {
    "locale" => locale,
    "inherited_from" => File.basename(dir),
    "formats" => formats,
    "skeletons" => skeletons
  }
  # CLDR 49 date/time additions (rhoella/rhoella-cldr#176).
  dom = day_of_months(data)
  payload["day_of_months"] = dom if dom
  append_items = data.dig("dateTimeFormats", "appendItems")
  payload["append_items"] = append_items if append_items.is_a?(Hash) && !append_items.empty?
  separators = data.dig("dateTimeFormats", "numericSeparators")
  if separators.is_a?(Hash) && !separators.empty?
    payload["numeric_separators"] = {
      "numeric_date_separator" => separators["numericDateSeparator"],
      "numeric_time_separator" => separators["numericTimeSeparator"],
    }.compact
  end
  pbs = placeholder_boundary_spacing(locale)
  payload["placeholder_boundary_spacing"] = pbs unless pbs.empty?
  manifest["artifacts"]["#{locale}.json"] = write_sealed("#{locale}.json", payload)
end

File.write(File.join(DATA, "manifest.json"), JSON.pretty_generate(manifest) << "\n")

pkg_manifest["artifacts"] = pkg_manifest["artifacts"].reject { |k, _| k.start_with?("date-formats/") }
pkg_manifest["artifacts"].merge!(manifest["artifacts"].transform_keys { |k| "date-formats/#{k}" })
pkg_manifest["artifacts"]["date-formats/manifest.json"] = {
  "sha256" => Digest::SHA256.file(File.join(DATA, "manifest.json")).hexdigest,
  "bytes" => File.size(File.join(DATA, "manifest.json")),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked date formats: #{baked_locales.size} locales " \
     "(#{manifest['artifacts'].size} sealed artifacts, CLDR #{CLDR_RELEASE})"
