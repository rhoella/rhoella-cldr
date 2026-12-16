# frozen_string_literal: true

# The currency-fractions bake (rhoella/rhoella#193): the CLDR currency
# fraction metadata from CLDR 49 cldr-core supplemental currencyData.json
# (`supplemental.currencyData.fractions`) — the per-currency decimal
# digits and rounding increments, regular and cash. TR35's defaults are
# applied at bake time: digits 2, rounding 0; cashDigits defaults to
# digits and cashRounding to rounding. Sealed into the global
# data/currency-fractions.json. OFFLINE tooling like bake_cldr.rb: CI
# never re-bakes; it verifies the seal.
#
#   ruby tools/bake_currency_fractions.rb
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
SOURCE = File.join(TREE, "cldr-core", "supplemental", "currencyData.json")

raise "missing #{SOURCE} — extract the cldr-json zip into the cache" unless File.file?(SOURCE)

# A fraction record with the TR35 defaults applied: the integer
# `digits` / `rounding`, and `cash_digits` / `cash_rounding` falling to
# the regular values when the entry omits them.
def fraction_record(entry, code)
  digits = Integer(entry.fetch("_digits"))
  rounding = Integer(entry.fetch("_rounding"))
  cash_digits = entry.key?("_cashDigits") ? Integer(entry["_cashDigits"]) : digits
  cash_rounding = entry.key?("_cashRounding") ? Integer(entry["_cashRounding"]) : rounding
  {
    "digits" => digits,
    "rounding" => rounding,
    "cash_digits" => cash_digits,
    "cash_rounding" => cash_rounding,
  }.tap do |record|
    record.each do |name, value|
      raise "#{code}: #{name} out of range (#{value})" if value.negative?
    end
  end
end

fractions = JSON.parse(File.read(SOURCE)).dig("supplemental", "currencyData", "fractions")
raise "missing supplemental.currencyData.fractions in #{SOURCE}" unless fractions.is_a?(Hash)

default_entry = fractions["DEFAULT"]
raise "missing the DEFAULT fraction entry" unless default_entry.is_a?(Hash)

codes = fractions.keys.reject { |code| code == "DEFAULT" }.sort
resolved = codes.to_h do |code|
  [code, fraction_record(fractions[code], code)]
end

payload = {
  "cldr_release" => CLDR_RELEASE,
  "default" => fraction_record(default_entry, "DEFAULT"),
  "fractions" => resolved,
}

path = File.expand_path("data/currency-fractions.json", Dir.pwd)
File.write(path, JSON.generate(payload) << "\n")

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
pkg_manifest["artifacts"]["currency-fractions.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked currency fractions: #{resolved.size} codes (CLDR #{CLDR_RELEASE})"
