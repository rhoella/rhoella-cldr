# frozen_string_literal: true

# The derived-annotations bake (rhoella/rhoella#251): per-locale emoji
# annotations for the derived emoji (skin-tone and gender sequences)
# from CLDR 49 cldr-annotations-derived-full, sealed into
# data/annotations-derived/<locale>.json (plus the family index
# data/annotations-derived/manifest.json). OFFLINE tooling like
# bake_cldr.rb: CI never re-bakes; it verifies the seal.
#
#   ruby tools/bake_annotations_derived.rb
#
# After EVERY bake: ruby tools/bake_delta.rb [previous-tag] — the
# machine-readable delta vs the previous release; CI fails when the
# committed delta.json is stale.

require "digest"
require "fileutils"
require "json"
require_relative "cache_dir"
require_relative "annotation_map_bin"

CLDR_RELEASE = ENV.fetch("CLDR_RELEASE", "49.1.0")
CLDR_CACHE_DIR = RhoellaCache.subdir("cldr", env_var: "CLDR_CACHE", legacy_dir: ".cldr-cache")
DERIVED_DIR = File.join(CLDR_CACHE_DIR, "cldr-json-#{CLDR_RELEASE}",
                        "cldr-annotations-derived-full", "annotationsDerived")
DATA = File.expand_path("data/annotations-derived", Dir.pwd)

raise "missing #{DERIVED_DIR} — extract the cldr-json zip into the cache" unless File.directory?(DERIVED_DIR)

ENTRY_FIELDS = %w[default tts].freeze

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

Dir.glob(File.join(DATA, "*.json")).each { |path| File.delete(path) }
Dir.glob(File.join(DATA, "*.bin")).each { |path| File.delete(path) }

manifest = {
  "cldr_release" => CLDR_RELEASE,
  "artifacts" => {},
  "baked" => {},
}

entry_count = 0
baked_locales.each do |locale|
  file = File.join(DERIVED_DIR, locale, "annotations.json")
  next unless File.file?(file)

  source = JSON.parse(File.read(file)).dig("annotationsDerived", "annotations")
  next unless source.is_a?(Hash) && !source.empty?

  annotations = source.keys.sort.to_h do |emoji|
    record = source[emoji]
    raise "malformed annotation record for #{locale}/#{emoji.inspect}" unless record.is_a?(Hash)

    fields = record.keys
    unless fields.all? { |field| ENTRY_FIELDS.include?(field) }
      raise "unknown annotation field in #{locale}/#{emoji.inspect}: #{fields.inspect}"
    end
    unless fields.all? { |field| record[field].is_a?(Array) && record[field].all? { |item| item.is_a?(String) } }
      raise "malformed annotation values for #{locale}/#{emoji.inspect}"
    end

    ordered = {}
    ordered["default"] = record["default"] if record.key?("default")
    ordered["tts"] = record["tts"] if record.key?("tts")
    [emoji, ordered]
  end

  entry_count += annotations.size
  manifest["artifacts"]["#{locale}.json"] = write_sealed(
    "#{locale}.json",
    "cldr_release" => CLDR_RELEASE,
    "locale" => locale,
    "annotations" => annotations
  )
  map_bin = AnnotationMapBin.build(release: CLDR_RELEASE, locale: locale, annotations: annotations)
  File.binwrite(File.join(DATA, "#{locale}.bin"), map_bin)
  manifest["baked"]["#{locale}.bin"] = {
    "sha256" => Digest::SHA256.hexdigest(map_bin),
    "bytes" => map_bin.bytesize,
    "source" => "#{locale}.json",
    "format" => AnnotationMapBin::FORMAT,
  }
end

raise "no derived annotation locales baked" if manifest["artifacts"].empty?

File.write(File.join(DATA, "manifest.json"), JSON.pretty_generate(manifest) << "\n")

pkg_manifest["artifacts"] = pkg_manifest["artifacts"].reject { |k, _| k.start_with?("annotations-derived/") }
pkg_manifest["artifacts"].merge!(manifest["artifacts"].transform_keys { |k| "annotations-derived/#{k}" })
pkg_manifest["artifacts"]["annotations-derived/manifest.json"] = {
  "sha256" => Digest::SHA256.file(File.join(DATA, "manifest.json")).hexdigest,
  "bytes" => File.size(File.join(DATA, "manifest.json")),
}
pkg_manifest["baked"] = (pkg_manifest["baked"] || {}).reject { |k, _| k.start_with?("annotations-derived/") }
pkg_manifest["baked"].merge!(
  manifest["baked"].to_h do |name, entry|
    ["annotations-derived/#{name}", entry.merge("source" => "annotations-derived/#{entry['source']}")]
  end,
)
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked derived annotations: #{manifest['artifacts'].size} locales " \
     "(#{entry_count} entries, CLDR #{CLDR_RELEASE})"
