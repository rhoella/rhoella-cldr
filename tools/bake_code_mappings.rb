# frozen_string_literal: true

# The code-mappings bake (rhoella/rhoella#495, rhoella/rhoella-cldr#191):
# the CLDR 49.1 code mappings from cldr-core supplemental
# codeMappings.json — the 492 codes' alpha-3, numeric and FIPS 10-4
# equivalents (kept as strings verbatim: "AD" -> numeric "020", alpha3
# "AND", fips10 "AN"; the numeric strings are not zero-padded in CLDR,
# e.g. the currency code "ALL" -> numeric "8"). The 2-letter keys are
# territories (309: alpha3 307, numeric 303, fips10 149), the 3-letter
# keys are currency codes (183, numeric only). Sealed into the global
# data/code-mappings.json.
# OFFLINE tooling like bake_cldr.rb: CI never re-bakes; it verifies the
# seal.
#
#   ruby tools/bake_code_mappings.rb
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
SOURCE = File.join(TREE, "cldr-core", "supplemental", "codeMappings.json")

raise "missing #{SOURCE} — extract the cldr-json zip into the cache" unless File.file?(SOURCE)

source = JSON.parse(File.read(SOURCE)).dig("supplemental", "codeMappings")
raise "missing supplemental.codeMappings in #{SOURCE}" unless source.is_a?(Hash) && !source.empty?

FIELDS = { "_numeric" => "numeric", "_alpha3" => "alpha3", "_fips10" => "fips10" }.freeze

mappings = source.keys.sort.to_h do |code|
  entry = source[code]
  raise "malformed codeMappings entry #{code.inspect}" unless entry.is_a?(Hash)

  unknown = entry.keys - FIELDS.keys
  raise "unknown field #{unknown.inspect} on code #{code}" unless unknown.empty?

  record = {}
  %w[alpha3 fips10 numeric].each do |field|
    source_key = FIELDS.key(field)
    next unless entry.key?(source_key)

    value = entry[source_key]
    raise "malformed #{field} #{value.inspect} on code #{code}" unless value.is_a?(String) && !value.empty?

    record[field] = value
  end
  [code, record]
end

raise "code mapping count #{mappings.size} != pinned 492" unless mappings.size == 492
raise "empty code mapping codes changed" unless mappings.select { |_, r| r.empty? }.keys == %w[EA IC]

# spot pins (leading zeros preserved as strings)
raise "AD mapping changed" unless mappings["AD"] == { "alpha3" => "AND", "fips10" => "AN", "numeric" => "020" }
raise "AA mapping changed" unless mappings["AA"] == { "alpha3" => "AAA", "numeric" => "958" }
raise "USD mapping changed" unless mappings["USD"] == { "numeric" => "840" }
raise "ALL mapping changed" unless mappings["ALL"] == { "numeric" => "8" }

path = File.expand_path("data/code-mappings.json", Dir.pwd)
File.write(path, JSON.generate("cldr_release" => CLDR_RELEASE, "mappings" => mappings) << "\n")

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
pkg_manifest["artifacts"]["code-mappings.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked code mappings: #{mappings.size} codes (CLDR #{CLDR_RELEASE}), #{File.size(path)} bytes"
