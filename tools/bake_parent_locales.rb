# frozen_string_literal: true

# The parent-locales bake (rhoella/rhoella#206): the CLDR parent-locale
# overrides from CLDR 49 cldr-core supplemental parentLocales.json — the
# main-component parentLocale map (198 entries: en-AU → en-001,
# pt-AO → pt-PT, es-AR → es-419, hi-Latn → en-IN, zh-Hant → und,
# zh-Hant-MO → zh-Hant-HK, …), the collation-component map (5 entries:
# yue → zh-Hant, yue-CN → zh-Hans, …), and the nonlikelyScript rule
# (a lang-script locale whose script is not the language's likely
# script has the root parent, und) — plus the base-language likely
# scripts derived from likelySubtags.json (the rule's input). Sealed
# into the global data/parent-locales.json. OFFLINE tooling like
# bake_cldr.rb: CI never re-bakes; it verifies the seal.
#
#   ruby tools/bake_parent_locales.rb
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
SOURCE = File.join(TREE, "cldr-core", "supplemental", "parentLocales.json")
LIKELY_SOURCE = File.join(TREE, "cldr-core", "supplemental", "likelySubtags.json")

[SOURCE, LIKELY_SOURCE].each do |file|
  raise "missing #{file} — extract the cldr-json zip into the cache" unless File.file?(file)
end

source = JSON.parse(File.read(SOURCE)).dig("supplemental", "parentLocales")
raise "missing supplemental.parentLocales in #{SOURCE}" unless source.is_a?(Hash)

parent_locale = source["parentLocale"]
raise "missing parentLocale map in #{SOURCE}" unless parent_locale.is_a?(Hash) && !parent_locale.empty?

# Every entry: a non-empty locale id key to a non-empty parent id.
parent_locale.each do |locale, parent|
  unless locale.is_a?(String) && !locale.empty? && parent.is_a?(String) && !parent.empty?
    raise "malformed parentLocale entry #{locale.inspect} → #{parent.inspect}"
  end
end

# The component-specific parentLocale maps: CLDR 49 carries only the
# collations overrides; the other component maps are empty (a future
# CLDR that fills them fails this bake loudly).
%w[segmentations grammaticalFeatures plurals].each do |component|
  table = source[component]
  raise "unexpected #{component} parentLocale map (not modeled)" unless table.nil? || table.empty?
end

collations = source["collations"] || {}
raise "malformed collations parentLocale map" unless collations.is_a?(Hash)

collations.each do |locale, parent|
  unless locale.is_a?(String) && !locale.empty? && parent.is_a?(String) && !parent.empty?
    raise "malformed collations entry #{locale.inspect} → #{parent.inspect}"
  end
end

rules = source.dig("_localeRules", "parentLocale")
raise "missing _localeRules.parentLocale in #{SOURCE}" unless rules.is_a?(Hash)

nonlikely_script = rules["nonlikelyScript"]
raise "missing nonlikelyScript rule in #{SOURCE}" unless nonlikely_script.is_a?(String) && !nonlikely_script.empty?
# CLDR XML names the root locale "root" while the parentLocale map uses
# the BCP-47 form "und" — normalize to the map's form.
nonlikely_script = "und" if nonlikely_script == "root"

# The base-language likely scripts (the nonlikelyScript rule's input):
# the script component of each language-only likelySubtags entry.
likely = JSON.parse(File.read(LIKELY_SOURCE)).dig("supplemental", "likelySubtags")
raise "missing supplemental.likelySubtags in #{LIKELY_SOURCE}" unless likely.is_a?(Hash)

likely_scripts = {}
likely.each do |key, value|
  next if key.include?("-")

  parts = value.to_s.split("-")
  script = parts[1]
  unless parts.size == 3 && script.is_a?(String) && script.match?(/\A[A-Z][a-z]{3}\z/)
    raise "malformed likely subtag #{key.inspect} → #{value.inspect}"
  end
  likely_scripts[key] = script
end
raise "no base-language likely scripts" if likely_scripts.empty?

sorted = lambda do |table|
  table.keys.sort.to_h { |key| [key, table[key]] }
end

path = File.expand_path("data/parent-locales.json", Dir.pwd)
File.write(
  path,
  JSON.generate(
    "cldr_release" => CLDR_RELEASE,
    "parent_locales" => sorted.call(parent_locale),
    "collations" => sorted.call(collations),
    "nonlikely_script" => nonlikely_script,
    "likely_scripts" => sorted.call(likely_scripts)
  ) << "\n"
)

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
pkg_manifest["artifacts"]["parent-locales.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked parent locales: #{parent_locale.size} overrides, #{collations.size} collation overrides, " \
     "#{likely_scripts.size} likely scripts (CLDR #{CLDR_RELEASE})"
