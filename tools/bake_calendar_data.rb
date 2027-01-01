# frozen_string_literal: true

# The calendar-data bake (rhoella/rhoella#495, rhoella/rhoella-cldr#191):
# the CLDR 49.1 calendar metadata from cldr-core supplemental
# calendarData.json — the 18 calendars' calendar system (solar, lunar,
# lunisolar, other), their era records (start, end, code, aliases) and
# the era inheritance (japanese inherits the gregorian eras). Sealed into
# the global data/calendar-data.json.
# OFFLINE tooling like bake_cldr.rb: CI never re-bakes; it verifies the
# seal.
#
#   ruby tools/bake_calendar_data.rb
#
# After EVERY bake: ruby tools/bake_delta.rb [previous-tag] — the
# machine-readable delta vs the previous release; CI fails when the
# committed delta.json is stale.

require "digest"
require "json"
require_relative "cache_dir"

CLDR_RELEASE = ENV.fetch("CLDR_RELEASE", "49.1.0")
CLDR_CACHE_DIR = RhoellaCache.subdir("cldr", env_var: "CLDR_CACHE", legacy_dir: ".cldr-cache")
TREE = File.join(CLDR_CACHE_DIR, "cldr-json-#{CLDR_RELEASE}")
SOURCE = File.join(TREE, "cldr-core", "supplemental", "calendarData.json")

raise "missing #{SOURCE} — extract the cldr-json zip into the cache" unless File.file?(SOURCE)

source = JSON.parse(File.read(SOURCE)).dig("supplemental", "calendarData")
raise "missing supplemental.calendarData in #{SOURCE}" unless source.is_a?(Hash) && !source.empty?

def era_record(index, entry)
  raise "malformed era #{index.inspect}" unless entry.is_a?(Hash)

  unknown = entry.keys - %w[_code _start _end _aliases]
  raise "unknown era field #{unknown.inspect} at #{index}" unless unknown.empty?

  record = {}
  record["code"] = entry["_code"] if entry.key?("_code")
  record["start"] = entry["_start"] if entry.key?("_start")
  record["end"] = entry["_end"] if entry.key?("_end")
  if entry.key?("_aliases")
    aliases = entry["_aliases"]
    unless aliases.is_a?(String) && !aliases.strip.empty?
      raise "malformed era aliases #{aliases.inspect} at #{index}"
    end

    record["aliases"] = aliases.split
  end
  record.each_value do |v|
    next if v.is_a?(Array)

    raise "malformed era value #{v.inspect} at #{index}" unless v.is_a?(String) && !v.empty?
  end
  record
end

calendars = source.keys.sort.to_h do |calendar|
  entry = source[calendar]
  raise "malformed calendarData entry #{calendar.inspect}" unless entry.is_a?(Hash)

  unknown = entry.keys - %w[calendarSystem eras inheritEras]
  raise "unknown field #{unknown.inspect} on calendar #{calendar}" unless unknown.empty?

  record = {}
  if entry.key?("calendarSystem")
    system = entry["calendarSystem"]
    unless system.is_a?(String) && !system.empty?
      raise "malformed calendarSystem #{system.inspect} on #{calendar}"
    end

    record["calendar_system"] = system
  end
  if entry.key?("inheritEras")
    inherit = entry["inheritEras"]
    unless inherit.is_a?(Hash) && inherit.keys == ["_calendar"] && inherit["_calendar"].is_a?(String)
      raise "malformed inheritEras #{inherit.inspect} on #{calendar}"
    end

    record["inherit_eras"] = { "calendar" => inherit["_calendar"] }
  end

  eras_src = entry["eras"]
  eras = []
  unless eras_src.nil?
    raise "malformed eras on #{calendar}" unless eras_src.is_a?(Hash)

    eras_src.keys.sort_by { |idx| Integer(idx, 10) }.each do |idx|
      eras << era_record(idx, eras_src[idx])
    end
  end
  record["eras"] = eras
  [calendar, record]
end

era_total = calendars.values.sum { |c| c["eras"].size }
raise "calendar count #{calendars.size} != pinned 18" unless calendars.size == 18
raise "era count #{era_total} != pinned 29" unless era_total == 29

# spot pins
raise "gregorian eras changed" unless calendars.dig("gregorian", "eras") ==
                                      [
                                        { "code" => "bce", "end" => "0-12-31", "aliases" => ["bc"] },
                                        { "code" => "ce", "start" => "1-01-01", "aliases" => ["ad"] },
                                      ]
raise "generic eras changed" unless calendars.dig("generic", "eras") == []
raise "japanese inherit changed" unless calendars.dig("japanese", "inherit_eras") == { "calendar" => "gregorian" } &&
                                        calendars.dig("japanese", "eras").size == 5

path = File.expand_path("data/calendar-data.json", Dir.pwd)
File.write(path, JSON.generate("cldr_release" => CLDR_RELEASE, "calendars" => calendars) << "\n")

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
pkg_manifest["artifacts"]["calendar-data.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked calendar data: #{calendars.size} calendars, #{era_total} era records " \
     "(CLDR #{CLDR_RELEASE}), #{File.size(path)} bytes"
