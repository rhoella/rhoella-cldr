# frozen_string_literal: true

# The day-periods bake (rhoella/rhoella#199): the CLDR day-period rule
# tables from CLDR 49 cldr-core supplemental dayPeriods.json — the
# per-locale `format` and `selection` rule sets (the variable periods
# with `from`/`before` intervals, some spanning midnight, and the fixed
# `at` points noon/midnight). The bake validates every rule shape and
# the exact 24-hour coverage (each minute of the day covered once).
# Sealed into the global data/day-period-rules.json. OFFLINE tooling
# like bake_cldr.rb: CI never re-bakes; it verifies the seal.
#
#   ruby tools/bake_day_periods.rb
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
SOURCE = File.join(TREE, "cldr-core", "supplemental", "dayPeriods.json")

raise "missing #{SOURCE} — extract the cldr-json zip into the cache" unless File.file?(SOURCE)

TIME = /\A(\d{2}):(\d{2})\z/

# A "HH:MM" time in minutes since 00:00; "24:00" (1440) is allowed for
# the `before` bound only.
def minutes(value, label, allow_24: false)
  match = TIME.match(value.to_s)
  raise "invalid time #{value.inspect} in #{label}" unless match

  hour = match[1].to_i
  minute = match[2].to_i
  return 1440 if allow_24 && hour == 24 && minute.zero?
  raise "invalid time #{value.inspect} in #{label}" if hour > 23 || minute > 59

  hour * 60 + minute
end

# One rule table in the artifact's shape: {name => {"from", "before"} |
# {"at"}}. Validates the rule shapes and the 24-hour coverage.
def bake_table(raw, locale, kind)
  raise "missing #{kind} rules for #{locale}" unless raw.is_a?(Hash) && !raw.empty?

  coverage = Array.new(1440, 0)
  table = {}
  raw.keys.sort.each do |name|
    rule = raw[name]
    keys = rule.keys.sort
    if keys == ["_at"]
      minutes(rule["_at"], "#{locale}/#{kind}/#{name}")
      table[name] = { "at" => rule["_at"] }
    elsif keys == ["_before", "_from"]
      from = minutes(rule["_from"], "#{locale}/#{kind}/#{name}")
      before = minutes(rule["_before"], "#{locale}/#{kind}/#{name}", allow_24: true)
      raise "#{locale}/#{kind}/#{name}: empty interval" if from == before

      if before > from
        (from...before).each { |t| coverage[t] += 1 }
      else
        (from...1440).each { |t| coverage[t] += 1 }
        (0...before).each { |t| coverage[t] += 1 }
      end
      table[name] = { "from" => rule["_from"], "before" => rule["_before"] }
    else
      raise "#{locale}/#{kind}/#{name}: unexpected rule shape #{keys.inspect}"
    end
  end

  uncovered = coverage.each_index.reject { |t| coverage[t] == 1 }
  unless uncovered.empty?
    raise "#{locale}/#{kind}: #{uncovered.size} minute(s) not covered exactly once " \
          "(first #{uncovered.first})"
  end

  table
end

source = JSON.parse(File.read(SOURCE))
format_set = source.dig("supplemental", "dayPeriodRuleSet")
selection_set = source.dig("supplemental", "dayPeriodRuleSet-type-selection")
raise "missing supplemental.dayPeriodRuleSet in #{SOURCE}" unless format_set.is_a?(Hash)
unless selection_set.is_a?(Hash)
  raise "missing supplemental.dayPeriodRuleSet-type-selection in #{SOURCE}"
end

unless format_set.keys.sort == selection_set.keys.sort
  raise "the format and selection rule sets cover different locales"
end

locales = format_set.keys.sort.to_h do |locale|
  [locale, {
    "format" => bake_table(format_set[locale], locale, "format"),
    "selection" => bake_table(selection_set[locale], locale, "selection"),
  }]
end

path = File.expand_path("data/day-period-rules.json", Dir.pwd)
File.write(path, JSON.generate("cldr_release" => CLDR_RELEASE, "locales" => locales) << "\n")

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
pkg_manifest["artifacts"]["day-period-rules.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked day-period rules: #{locales.size} locales (CLDR #{CLDR_RELEASE})"
