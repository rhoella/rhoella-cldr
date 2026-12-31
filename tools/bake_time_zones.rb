# frozen_string_literal: true

# The time-zones bake (rhoella/rhoella#184): the CLDR timeZoneNames
# vocabulary — per-locale format templates, metazone names and zone
# overrides/exemplar cities — from CLDR 49 cldr-dates-full, plus the
# derived current zone → metazone mapping from cldr-core supplemental
# metaZones.json. Sealed into data/time-zones/<locale>.json (96 locales),
# data/time-zones/manifest.json (family index) and the global
# data/time-zone-metazones.json. OFFLINE tooling like bake_cldr.rb: CI
# never re-bakes; it verifies the seal.
#
#   ruby tools/bake_time_zones.rb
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
TREE = File.join(CLDR_CACHE_DIR, "cldr-json-#{CLDR_RELEASE}")
DATES_DIR = File.join(TREE, "cldr-dates-full", "main")
DATA = File.expand_path("data/time-zones", Dir.pwd)

raise "missing #{DATES_DIR} — extract the cldr-json zip into the cache" unless File.directory?(DATES_DIR)

# The format templates kept: the plain keys, plus the CLDR 49 alt-utc
# forms of gmtFormat/gmtUnknownFormat (rhoella/rhoella-cldr#176: the
# localized "UTC" equivalents — UTC{0}, UTC+? — new in CLDR 49; the
# other -alt- variants stay out, the same variant discipline as the
# calendar eras).
FORMAT_KEYS = {
  "hourFormat" => "hour_format",
  "gmtFormat" => "gmt_format",
  "gmtFormat-alt-utc" => "gmt_format_alt_utc",
  "gmtUnknownFormat" => "gmt_unknown_format",
  "gmtUnknownFormat-alt-utc" => "gmt_unknown_format_alt_utc",
  "dualOffsetFormat" => "dual_offset_format",
  "regionFormat" => "region_format",
  "regionFormat-type-daylight" => "region_format_daylight",
  "regionFormat-type-standard" => "region_format_standard",
  "fallbackFormat" => "fallback_format",
}.freeze

NAME_KINDS = %w[generic standard daylight].freeze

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

def bake_formats(tz)
  FORMAT_KEYS.filter_map do |cldr_key, key|
    [key, tz[cldr_key]] if tz[cldr_key].is_a?(String)
  end.to_h
end

# One width table ({kind => name}), keeping only the known kinds (the
# -alt- variants stay out).
def bake_kinds(table)
  return nil unless table.is_a?(Hash)

  kept = table.slice(*NAME_KINDS)
  kept.empty? ? nil : kept
end

def bake_widths(value)
  out = {}
  %w[long short].each do |width|
    kinds = bake_kinds(value[width])
    out[width] = kinds if kinds
  end
  out.empty? ? nil : out
end

def bake_metazones(tz)
  (tz["metazone"] || {}).filter_map do |name, value|
    [name, bake_widths(value)]
  end.to_h
end

# The per-zone table: the zone tree flattened to slash-joined zone ids
# (America/Argentina/Rio_Gallegos). A zone entry keeps its
# exemplar_city and any explicit long/short name tables (CLDR 49
# carries names only for Etc/UTC); the -alt- keys stay out.
def flatten_zones(tree, prefix = "", out = {})
  tree.each do |key, value|
    next unless value.is_a?(Hash)

    id = prefix.empty? ? key : "#{prefix}/#{key}"
    if value["_type"] == "zone" || value.key?("long") || value.key?("short") ||
       value.key?("exemplarCity")
      entry = {}
      entry["exemplar_city"] = value["exemplarCity"] if value["exemplarCity"].is_a?(String)
      %w[long short].each do |width|
        kinds = bake_kinds(value[width])
        entry[width] = kinds if kinds
      end
      out[id] = entry unless entry.empty?
    else
      flatten_zones(value, id, out)
    end
  end
  out
end

# The derived current zone → metazone mapping: the last metazoneInfo
# entry only, when it is open-ended (no `_to` bound). A zone whose
# history ends with a `_to` has no current metazone (CLDR 49:
# Antarctica/Palmer, Asia/Amman, Asia/Damascus, Pacific/Bougainville).
def current_metazone(entries)
  last = entries.last
  return nil unless last.is_a?(Hash)

  use = last["usesMetazone"]
  return nil unless use.is_a?(Hash) && !use.key?("_to")

  use["_mzone"]
end

def flatten_metazone_info(tree, out, prefix = [])
  tree.each do |key, value|
    if value.is_a?(Array)
      zone = (prefix + [key]).join("/")
      mzone = current_metazone(value)
      out[zone] = mzone if mzone
    elsif value.is_a?(Hash)
      flatten_metazone_info(value, out, prefix + [key])
    end
  end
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
  raise "no time-zones data for #{locale} (or its parents)" unless dir

  file = File.join(dir, "timeZoneNames.json")
  raise "missing timeZoneNames.json for #{locale} (#{dir})" unless File.file?(file)

  found = File.basename(dir)
  tz = JSON.parse(File.read(file)).dig("main", found, "dates", "timeZoneNames")
  raise "missing timeZoneNames for #{locale}" unless tz

  payload = {
    "cldr_release" => CLDR_RELEASE,
    "locale" => locale,
    "formats" => bake_formats(tz),
    "metazones" => bake_metazones(tz),
    "zones" => flatten_zones(tz["zone"] || {}),
  }
  payload["inherited_from"] = found unless found == locale
  manifest["artifacts"]["#{locale}.json"] = write_sealed("#{locale}.json", payload)
end

File.write(File.join(DATA, "manifest.json"), JSON.pretty_generate(manifest) << "\n")

meta_zones = JSON.parse(File.read(File.join(TREE, "cldr-core", "supplemental", "metaZones.json")))
zone_metazones = flatten_metazone_info(
  meta_zones.dig("supplemental", "metaZones", "metazoneInfo", "timezone") || {}, {}
)
metazone_payload = {
  "cldr_release" => CLDR_RELEASE,
  "metazones" => zone_metazones.sort.to_h,
}
meta_path = File.expand_path("data/time-zone-metazones.json", Dir.pwd)
File.write(meta_path, JSON.generate(metazone_payload) << "\n")

pkg_manifest["artifacts"] = pkg_manifest["artifacts"].reject { |k, _| k.start_with?("time-zones/") }
pkg_manifest["artifacts"].merge!(manifest["artifacts"].transform_keys { |k| "time-zones/#{k}" })
pkg_manifest["artifacts"]["time-zones/manifest.json"] = {
  "sha256" => Digest::SHA256.file(File.join(DATA, "manifest.json")).hexdigest,
  "bytes" => File.size(File.join(DATA, "manifest.json")),
}
pkg_manifest["artifacts"]["time-zone-metazones.json"] = {
  "sha256" => Digest::SHA256.file(meta_path).hexdigest,
  "bytes" => File.size(meta_path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked time zones: #{baked_locales.size} locales " \
     "(#{manifest['artifacts'].size} locale artifacts, #{zone_metazones.size} zone→metazone, " \
     "CLDR #{CLDR_RELEASE})"
