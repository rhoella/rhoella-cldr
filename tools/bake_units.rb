# frozen_string_literal: true

# The units bake (rhoella#40): per-locale unit display names, pluralized
# unit patterns, and the compound patterns from CLDR 49 cldr-units-full,
# sealed into data/units/<locale>.json. OFFLINE tooling like
# bake_cldr.rb: CI never re-bakes; it verifies the seal.
#
#   ruby tools/bake_units.rb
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
UNITS_DIR = File.join(CLDR_CACHE_DIR, "cldr-json-#{CLDR_RELEASE}", "cldr-units-full", "main")
DATA = File.expand_path("data/units", Dir.pwd)

raise "missing #{UNITS_DIR} — extract the cldr-json zip into the cache" unless File.directory?(UNITS_DIR)

FORMS = %w[long short narrow].freeze
COMPOUND_KEYS = { "per" => "per", "times" => "times", "power2" => "power2", "power3" => "power3" }.freeze

def write_sealed(name, payload)
  FileUtils.mkdir_p(DATA)
  path = File.join(DATA, name)
  File.write(path, JSON.generate(payload) << "\n")
  { "sha256" => Digest::SHA256.file(path).hexdigest, "bytes" => File.size(path) }
end

# The locale's units directory through the subtag ladder.
def source_dir(locale)
  parts = locale.split("-")
  until parts.empty?
    candidate = File.join(UNITS_DIR, parts.join("-"))
    return candidate if File.directory?(candidate)

    parts.pop
  end
  nil
end

def display_units(from_dir)
  file = File.join(from_dir, "units.json")
  return {} unless File.file?(file)

  locale_key = File.basename(from_dir)
  JSON.parse(File.read(file)).dig("main", locale_key, "units") || {}
end

# One form's unit table: displayName + per-count patterns + perUnitPattern.
def bake_form(units, form)
  table = units[form]
  return {} unless table

  table.each_with_object({}) do |(key, value), out|
    next unless value.is_a?(Hash)
    next unless key.include?("-") # unit ids only (skip 10p*, durationUnit, compounds)
    next if key.start_with?("10p", "1024p", "durationUnit")

    patterns = {}
    grammatical = {}
    value.each do |field, text|
      if field =~ /\AunitPattern-count-(.+)\z/
        patterns[Regexp.last_match(1)] = text
      elsif (match = field.match(/\A([a-z]+)-count-(.+)\z/))
        grammatical[match[1]] ||= {}
        grammatical[match[1]][match[2]] = text
      end
    end
    entry = { "displayName" => value["displayName"], "patterns" => patterns }
    entry["gender"] = value["gender"] if value["gender"]
    unless grammatical.empty?
      entry["grammatical"] = grammatical.keys.sort.to_h do |name|
        [name, grammatical[name].keys.sort.to_h { |category| [category, grammatical[name][category]] }]
      end
    end
    entry["perUnitPattern"] = value["perUnitPattern"] if value["perUnitPattern"]
    # A few CLDR draft units (e.g. duration-day-person in ar/ca) carry
    # neither a display name nor patterns — nothing is servable, so the
    # bake does not claim the unit exists.
    next if entry["displayName"].nil? && patterns.empty?

    out[key] = entry
  end
end

# The compound patterns for one form (per / times / power2 / power3).
def bake_compounds(units, form)
  table = units[form]
  return {} unless table

  COMPOUND_KEYS.each_with_object({}) do |(kind, key), out|
    entry = table[key]
    next unless entry.is_a?(Hash)

    pattern = entry["compoundUnitPattern"] || entry["compoundUnitPattern1"]
    out[kind] = pattern if pattern
    # power forms carry per-count variants too
    counts = entry.select { |field, _| field.start_with?("compoundUnitPattern1-count-") }
    out["#{kind}_counts"] = counts.transform_keys { |k| k.sub("compoundUnitPattern1-count-", "") } unless counts.empty?
  end
end

# The durationUnit patterns (TR35 durationUnit: a special type of unit
# used for composed time unit durations — "h:mm:ss"). The type is a
# skeleton key (hm / hms / ms); the locale's pattern sits at the top
# level of the units table as durationUnitPattern.
DURATION_TYPES = %w[hm hms ms].freeze

def bake_duration_patterns(units)
  DURATION_TYPES.each_with_object({}) do |type, out|
    entry = units["durationUnit-type-#{type}"]
    next unless entry.is_a?(Hash)

    pattern = entry["durationUnitPattern"]
    out[type] = pattern if pattern
  end
end

# The coordinateUnit patterns: the locale's degree/minute/second
# composition directions ("{0} east" / "東経{0}" / ...) and the form's
# display name ("cardinal direction" / "direction").
COORDINATE_DIRECTIONS = %w[east north south west].freeze

def bake_coordinate_unit(units, form)
  entry = units.dig(form, "coordinateUnit")
  return {} unless entry.is_a?(Hash)

  out = {}
  out["displayName"] = entry["displayName"] if entry["displayName"]
  COORDINATE_DIRECTIONS.each { |direction| out[direction] = entry[direction] if entry[direction] }
  out
end

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
baked_locales = pkg_manifest["locales"]
raise "no baked locales in data/manifest.json" if baked_locales.empty?

Dir.glob(File.join(DATA, "*.json")).each { |path| File.delete(path) }

manifest = { "cldr_release" => CLDR_RELEASE, "artifacts" => {} }

baked_locales.each do |locale|
  dir = source_dir(locale)
  raise "no units data for #{locale} (or its parents)" unless dir

  units = display_units(dir)
  payload = {
    "locale" => locale,
    "inherited_from" => File.basename(dir),
    "forms" => FORMS.to_h { |form| [form, bake_form(units, form)] },
    "compound" => FORMS.to_h { |form| [form, bake_compounds(units, form)] },
    "duration_patterns" => bake_duration_patterns(units),
    "coordinate_unit" => FORMS.to_h { |form| [form, bake_coordinate_unit(units, form)] },
  }
  manifest["artifacts"]["#{locale}.json"] = write_sealed("#{locale}.json", payload)
end

File.write(File.join(DATA, "manifest.json"), JSON.pretty_generate(manifest) << "\n")

pkg_manifest["artifacts"] = pkg_manifest["artifacts"].reject { |k, _| k.start_with?("units/") }
pkg_manifest["artifacts"].merge!(manifest["artifacts"].transform_keys { |k| "units/#{k}" })
pkg_manifest["artifacts"]["units/manifest.json"] = {
  "sha256" => Digest::SHA256.file(File.join(DATA, "manifest.json")).hexdigest,
  "bytes" => File.size(File.join(DATA, "manifest.json")),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked units: #{baked_locales.size} locales " \
     "(#{manifest['artifacts'].size - 1} sealed artifacts, CLDR #{CLDR_RELEASE})"
