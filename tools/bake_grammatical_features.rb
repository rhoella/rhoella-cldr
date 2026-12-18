# frozen_string_literal: true

# The grammatical-features bake (rhoella/rhoella#236): the CLDR 49
# grammatical data from cldr-core supplemental grammaticalFeatures.json
# (`supplemental.grammaticalData`) and gender.json
# (`supplemental.gender.personList`) — the nominal grammatical features
# each language inflects (61 locales: 49 with grammaticalCase /
# grammaticalGender / grammaticalDefiniteness value lists plus the
# scope="units" restricted lists where CLDR gives them; 12 locales
# listed with no features), the three grammatical derivation records
# (und root, de, fr: deriveCompound gender rules and deriveComponent
# plural/case rules per compound structure) and the 55-locale
# person-list gender policy (neutral / mixedNeutral / maleTaints).
# Sealed into the global data/grammatical-features.json.
# OFFLINE tooling like bake_cldr.rb: CI never re-bakes; it verifies the
# seal.
#
#   ruby tools/bake_grammatical_features.rb
#
# After EVERY bake: ruby tools/bake_delta.rb [previous-tag] — the
# machine-readable delta vs the previous release; CI fails when the
# committed delta.json is stale.

require "digest"
require "json"
require_relative "cache_dir"

CLDR_RELEASE = ENV.fetch("CLDR_RELEASE", "49.0.0")
CLDR_CACHE_DIR = RhoellaCache.subdir("cldr", env_var: "CLDR_CACHE", legacy_dir: ".cldr-cache")
SUPPLEMENTAL = File.join(CLDR_CACHE_DIR, "cldr-json-#{CLDR_RELEASE}", "cldr-core", "supplemental")
FEATURES_SOURCE = File.join(SUPPLEMENTAL, "grammaticalFeatures.json")
GENDER_SOURCE = File.join(SUPPLEMENTAL, "gender.json")

[FEATURES_SOURCE, GENDER_SOURCE].each do |file|
  raise "missing #{file} — extract the cldr-json zip into the cache" unless File.file?(file)
end

data = JSON.parse(File.read(FEATURES_SOURCE)).dig("supplemental", "grammaticalData")
raise "missing supplemental.grammaticalData in #{FEATURES_SOURCE}" unless data.is_a?(Hash)

person_list = JSON.parse(File.read(GENDER_SOURCE)).dig("supplemental", "gender", "personList")
raise "missing supplemental.gender.personList in #{GENDER_SOURCE}" unless person_list.is_a?(Hash)

FEATURES = {
  "grammaticalCase" => "grammatical_case",
  "grammaticalGender" => "grammatical_gender",
  "grammaticalDefiniteness" => "grammatical_definiteness"
}.freeze
FEATURE_ORDER = %w[grammatical_case grammatical_gender grammatical_definiteness].freeze

def string_list(value, context)
  unless value.is_a?(Array) && value.all? { |item| item.is_a?(String) && !item.empty? }
    raise "malformed string list for #{context}: #{value.inspect}"
  end
  value
end

locales = {}
derivations = {}

data.each do |key, record|
  if key.end_with?("-targets-nominal")
    locale = key.delete_suffix("-targets-nominal")
    unless locale.match?(/\A[a-z]{2,3}\z/)
      raise "malformed grammatical-features locale #{locale.inspect}"
    end
    raise "malformed record for #{key}: #{record.inspect}" unless record.is_a?(Hash)

    entry = {}
    units = {}
    record.each do |field, values|
      if (match = field.match(/\A(grammatical[A-Za-z]+)-scope-units\z/))
        target = FEATURES[match[1]]
        raise "unknown grammatical feature #{match[1].inspect} in #{key}" unless target

        units[target] = string_list(values, "#{key}/#{field}")
      else
        target = FEATURES[field]
        raise "unknown grammatical feature #{field.inspect} in #{key}" unless target

        list = string_list(values, "#{key}/#{field}")
        raise "empty #{field} in #{key}" if list.empty?

        entry[target] = list
      end
    end

    ordered = {}
    FEATURE_ORDER.each { |name| ordered[name] = entry[name] if entry.key?(name) }
    unless units.empty?
      ordered["units"] = {}
      FEATURE_ORDER.each do |name|
        ordered["units"][name] = units[name] if units.key?(name)
      end
    end
    locales[locale] = ordered
  else
    raise "malformed derivation record #{key.inspect}: #{record.inspect}" unless record.is_a?(Hash)
    raise "unknown derivation locale #{key.inspect}" unless %w[und de fr].include?(key)

    compound = {}
    component = {}
    record.each do |field, value|
      if (match = field.match(/\AderiveCompound-feature-([a-z]+)-structure-([a-z0-9]+)\z/))
        unless value.is_a?(String) && !value.empty?
          raise "malformed deriveCompound value for #{key}/#{field}: #{value.inspect}"
        end

        compound[match[1]] ||= {}
        compound[match[1]][match[2]] = value
      elsif (match = field.match(/\AderiveComponent-feature-([a-z]+)-structure-([a-z0-9]+)\z/))
        unless value.is_a?(Hash) && value.keys.sort == %w[_value0 _value1] &&
               [value["_value0"], value["_value1"]].all? { |v| v.is_a?(String) && !v.empty? }
          raise "malformed deriveComponent value for #{key}/#{field}: #{value.inspect}"
        end

        component[match[1]] ||= {}
        component[match[1]][match[2]] = {
          "value0" => value["_value0"],
          "value1" => value["_value1"]
        }
      else
        raise "unknown derivation field #{field.inspect} in #{key}"
      end
    end

    ordered_compound = compound.keys.sort.to_h do |feature|
      [feature, compound[feature].keys.sort.to_h { |structure| [structure, compound[feature][structure]] }]
    end
    ordered_component = component.keys.sort.to_h do |feature|
      [feature, component[feature].keys.sort.to_h { |structure| [structure, component[feature][structure]] }]
    end
    derivations[key] = {
      "derive_compound" => ordered_compound,
      "derive_component" => ordered_component
    }
  end
end

raise "no grammatical-features locales baked" if locales.empty?
raise "no grammatical derivations baked" unless derivations.keys.sort == %w[de fr und]

PERSON_LIST_TYPES = %w[neutral mixedNeutral maleTaints].freeze
person_list.each do |locale, kind|
  raise "malformed personList locale #{locale.inspect}" unless locale.is_a?(String) && !locale.empty?
  unless PERSON_LIST_TYPES.include?(kind)
    raise "malformed personList type for #{locale}: #{kind.inspect}"
  end
end

path = File.expand_path("data/grammatical-features.json", Dir.pwd)
File.write(
  path,
  JSON.generate(
    "cldr_release" => CLDR_RELEASE,
    "locales" => locales.keys.sort.to_h { |locale| [locale, locales[locale]] },
    "derivations" => derivations.keys.sort.to_h { |locale| [locale, derivations[locale]] },
    "person_list_gender" => person_list.keys.sort.to_h { |locale| [locale, person_list[locale]] }
  ) << "\n"
)

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
pkg_manifest["artifacts"]["grammatical-features.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked grammatical features: #{locales.size} locales " \
     "(#{locales.count { |_, record| record.empty? }} empty), " \
     "#{derivations.size} derivations, #{person_list.size} person-list genders (CLDR #{CLDR_RELEASE})"
