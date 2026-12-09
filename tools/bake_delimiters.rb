# frozen_string_literal: true

# The delimiters bake (rhoella#93's punctuation follow-up): per-locale
# CLDR delimiters — quotationStart/End, alternateQuotationStart/End —
# from CLDR 49 cldr-misc-full, sealed into data/delimiters/<locale>.json.
# OFFLINE tooling like bake_cldr.rb: CI never re-bakes; it verifies the
# seal.
#
#   ruby tools/bake_delimiters.rb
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
DELIM_DIR = File.join(CLDR_CACHE_DIR, "cldr-json-#{CLDR_RELEASE}", "cldr-misc-full", "main")
DATA = File.expand_path("data/delimiters", Dir.pwd)

raise "missing #{DELIM_DIR} — extract the cldr-json zip into the cache" unless File.directory?(DELIM_DIR)

def write_sealed(name, payload)
  FileUtils.mkdir_p(DATA)
  path = File.join(DATA, name)
  File.write(path, JSON.generate(payload) << "\n")
  { "sha256" => Digest::SHA256.file(path).hexdigest, "bytes" => File.size(path) }
end

# The locale's delimiters directory through the subtag ladder.
def source_dir(locale)
  parts = locale.split("-")
  until parts.empty?
    candidate = File.join(DELIM_DIR, parts.join("-"))
    return candidate if File.directory?(candidate)

    parts.pop
  end
  nil
end

def bake_delimiters(from_dir)
  file = File.join(from_dir, "delimiters.json")
  return {} unless File.file?(file)

  locale_key = File.basename(from_dir)
  raw = JSON.parse(File.read(file)).dig("main", locale_key, "delimiters") || {}
  # snake_case keys, the package's artifact convention.
  {
    "quotation_start" => raw["quotationStart"],
    "quotation_end" => raw["quotationEnd"],
    "alternate_quotation_start" => raw["alternateQuotationStart"],
    "alternate_quotation_end" => raw["alternateQuotationEnd"],
  }
end

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
baked_locales = pkg_manifest["locales"]
raise "no baked locales in data/manifest.json" if baked_locales.empty?

Dir.glob(File.join(DATA, "*.json")).each { |path| File.delete(path) }

manifest = { "cldr_release" => CLDR_RELEASE, "artifacts" => {} }

baked_locales.each do |locale|
  dir = source_dir(locale)
  raise "no delimiters data for #{locale} (or its parents)" unless dir

  delimiters = bake_delimiters(dir)
  raise "no delimiters for #{locale}" if delimiters.values.compact.empty?

  payload = {
    "locale" => locale,
    "inherited_from" => File.basename(dir),
    "delimiters" => delimiters,
  }
  manifest["artifacts"]["#{locale}.json"] = write_sealed("#{locale}.json", payload)
end

File.write(File.join(DATA, "manifest.json"), JSON.pretty_generate(manifest) << "\n")

pkg_manifest["artifacts"] = pkg_manifest["artifacts"].reject { |k, _| k.start_with?("delimiters/") }
pkg_manifest["artifacts"].merge!(manifest["artifacts"].transform_keys { |k| "delimiters/#{k}" })
pkg_manifest["artifacts"]["delimiters/manifest.json"] = {
  "sha256" => Digest::SHA256.file(File.join(DATA, "manifest.json")).hexdigest,
  "bytes" => File.size(File.join(DATA, "manifest.json")),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked delimiters: #{baked_locales.size} locales " \
     "(#{manifest['artifacts'].size} sealed artifacts, CLDR #{CLDR_RELEASE})"
