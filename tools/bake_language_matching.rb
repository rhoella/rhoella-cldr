# frozen_string_literal: true

# The language-matching bake (rhoella/rhoella#233): the CLDR written
# language-matching data from CLDR 49 cldr-core supplemental
# languageMatching.json (`supplemental.languageMatching["written-new"]`)
# — the 381 languageMatch rules (desired -> supported + distance, 349 of
# them oneway), the 6 paradigm locales (en, en-GB, es, es-419, pt-BR,
# pt-PT) and the 4 match variables ($americas 019, $cnsar HK+MO, $enUS
# AS+CA+GU+MH+MP+PH+PR+UM+US+VI, $maghreb MA+DZ+TN+LY+MR+EH), with the
# variable region sets expanded recursively over the territory
# containment (grouping children included: 019 -> the Americas -> 419
# -> its countries; 009 -> 053 054 057 061 QO -> …). Sealed into the
# global data/language-matching.json.
# OFFLINE tooling like bake_cldr.rb: CI never re-bakes; it verifies the
# seal.
#
#   ruby tools/bake_language_matching.rb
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
SOURCE = File.join(TREE, "cldr-core", "supplemental", "languageMatching.json")
TERRITORY_SOURCE = File.join(TREE, "cldr-core", "supplemental", "territoryContainment.json")

[SOURCE, TERRITORY_SOURCE].each do |file|
  raise "missing #{file} — extract the cldr-json zip into the cache" unless File.file?(file)
end

source = JSON.parse(File.read(SOURCE)).dig("supplemental", "languageMatching", "written-new")
raise "missing supplemental.languageMatching[\"written-new\"] in #{SOURCE}" unless source.is_a?(Hash)

# The territory containment closure for the match-variable expansion:
# containers' children including the grouping children (019 includes
# 419, which includes its countries; 009 includes 053 054 057 061 QO).
territory = JSON.parse(File.read(TERRITORY_SOURCE)).dig("supplemental", "territoryContainment")
raise "missing supplemental.territoryContainment in #{TERRITORY_SOURCE}" unless territory.is_a?(Hash)

children = Hash.new { |hash, key| hash[key] = [] }
territory.each do |key, entry|
  code = if key.end_with?("-status-grouping")
           key.delete_suffix("-status-grouping")
         elsif key.end_with?("-status-deprecated")
           nil
         else
           key
         end
  next unless code

  children[code].concat(entry["_contains"])
end

def expand_regions(token, children)
  seen = {}
  stack = [token]
  until stack.empty?
    code = stack.pop
    next if seen.key?(code)

    seen[code] = true
    stack.concat(children[code]) if children.key?(code)
  end
  seen.keys.sort
end

paradigm_locales = source["paradigmLocales"]["_locales"]
unless paradigm_locales.is_a?(Array) && !paradigm_locales.empty? &&
       paradigm_locales.all? { |loc| loc.is_a?(String) && !loc.empty? }
  raise "malformed paradigmLocales: #{paradigm_locales.inspect}"
end

match_variables = {}
match_variable_regions = {}
(source["matchVariables"] || {}).each do |name, entry|
  raise "malformed match variable #{name.inspect}" unless name.match?(/\A\$[A-Za-z0-9]+\z/)

  value = entry["_value"]
  unless value.is_a?(String) && !value.empty?
    raise "malformed match variable value for #{name}: #{value.inspect}"
  end

  match_variables[name] = value
  regions = {}
  value.split("+").each do |token|
    raise "malformed match variable token #{token.inspect} in #{name}" if token.empty?

    expand_regions(token, children).each { |region| regions[region] = true }
  end
  raise "empty match variable expansion for #{name}" if regions.empty?

  match_variable_regions[name] = regions.keys.sort
end

rules = source["languageMatch"]
raise "missing languageMatch rules" unless rules.is_a?(Array) && !rules.empty?

language_match = rules.map do |rule|
  desired = rule["_desired"]
  supported = rule["_supported"]
  distance = rule["_distance"]
  oneway = rule["_oneway"]
  [desired, supported].each do |value|
    unless value.is_a?(String) && !value.empty?
      raise "malformed languageMatch rule #{rule.inspect}"
    end
  end
  unless desired.count("-") == supported.count("-")
    raise "languageMatch rule level mismatch: #{rule.inspect}"
  end
  unless distance.is_a?(Integer) && distance.positive?
    raise "malformed distance in #{rule.inspect}"
  end
  if rule.key?("_oneway") && oneway != true
    raise "unexpected oneway #{oneway.inspect} in #{rule.inspect}"
  end

  record = { "desired" => desired, "supported" => supported, "distance" => distance }
  record["oneway"] = true if oneway
  record
end

path = File.expand_path("data/language-matching.json", Dir.pwd)
File.write(
  path,
  JSON.generate(
    "cldr_release" => CLDR_RELEASE,
    "paradigm_locales" => paradigm_locales,
    "match_variables" => match_variables.keys.sort.to_h { |name| [name, match_variables[name]] },
    "match_variable_regions" => match_variable_regions.keys.sort.to_h do |name|
      [name, match_variable_regions[name]]
    end,
    "language_match" => language_match
  ) << "\n"
)

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
pkg_manifest["artifacts"]["language-matching.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked language matching: #{language_match.size} rules " \
     "(#{language_match.count { |rule| rule["oneway"] }} oneway), " \
     "#{paradigm_locales.size} paradigm locales, " \
     "#{match_variables.size} match variables (CLDR #{CLDR_RELEASE})"
