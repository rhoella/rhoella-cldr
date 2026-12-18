# frozen_string_literal: true

# The person-names bake (rhoella/rhoella#245): per-locale person-name
# formats from CLDR 49 cldr-person-names-full, sealed into
# data/person-names/<locale>.json (plus the family index
# data/person-names/manifest.json). OFFLINE tooling like bake_cldr.rb:
# CI never re-bakes; it verifies the seal.
#
# The 96 baked locales: the 95 that carry a direct CLDR personNames
# file are sealed (en-US has none — it ladders to en). Each record:
# givenFirst / surnameFirst locale lists, formality, length,
# nativeSpaceReplacement, foreignSpaceReplacement, initial,
# initialSequence, the personName pattern graph (order x length x usage
# x formality) and sampleName.
#
#   ruby tools/bake_person_names.rb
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
NAMES_DIR = File.join(CLDR_CACHE_DIR, "cldr-json-#{CLDR_RELEASE}", "cldr-person-names-full", "main")
DATA = File.expand_path("data/person-names", Dir.pwd)

raise "missing #{NAMES_DIR} — extract the cldr-json zip into the cache" unless File.directory?(NAMES_DIR)

def write_sealed(name, payload)
  FileUtils.mkdir_p(DATA)
  path = File.join(DATA, name)
  File.write(path, JSON.generate(payload) << "\n")
  { "sha256" => Digest::SHA256.file(path).hexdigest, "bytes" => File.size(path) }
end

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
baked_locales = pkg_manifest["locales"]
raise "no baked locales in data/manifest.json" if baked_locales.empty?

# stale artifacts first (the locale set may have changed)
Dir.glob(File.join(DATA, "*.json")).each { |path| File.delete(path) }

manifest = {
  "cldr_release" => CLDR_RELEASE,
  "artifacts" => {},
}

baked_locales.each do |locale|
  file = File.join(NAMES_DIR, locale, "personNames.json")
  next unless File.file?(file)

  source = JSON.parse(File.read(file)).dig("main", locale, "personNames")
  next unless source.is_a?(Hash) && !source.empty?

  unless source["personName"].is_a?(Hash) && !source["personName"].empty?
    raise "missing personName graph for #{locale}"
  end

  manifest["artifacts"]["#{locale}.json"] = write_sealed(
    "#{locale}.json",
    "cldr_release" => CLDR_RELEASE,
    "locale" => locale,
    "person_names" => source
  )
end

raise "no person names baked" if manifest["artifacts"].empty?

File.write(File.join(DATA, "manifest.json"), JSON.pretty_generate(manifest) << "\n")

pkg_manifest["artifacts"] = pkg_manifest["artifacts"].reject { |k, _| k.start_with?("person-names/") }
pkg_manifest["artifacts"].merge!(manifest["artifacts"].transform_keys { |k| "person-names/#{k}" })
pkg_manifest["artifacts"]["person-names/manifest.json"] = {
  "sha256" => Digest::SHA256.file(File.join(DATA, "manifest.json")).hexdigest,
  "bytes" => File.size(File.join(DATA, "manifest.json")),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked person names: #{manifest['artifacts'].size} locales (CLDR #{CLDR_RELEASE})"
