# frozen_string_literal: true

# The annotations bake (rhoella/rhoella#239): per-locale emoji
# annotations from CLDR 49 cldr-annotations-full, sealed into
# data/annotations/<locale>.json (plus the family index
# data/annotations/manifest.json). OFFLINE tooling like bake_cldr.rb:
# CI never re-bakes; it verifies the seal.
#
# The 96 baked locales: the 78 that carry a direct CLDR annotations file
# are sealed (65 complete 1,975-entry maps and 13 partial override maps
# — en-AU 310, en-001 492, de-CH 188, es-419 1,405, …). The other baked
# locales resolve through the subtag ladder at lookup (en-US → en,
# de-AT → de); bo, eo and nb carry no annotation data.
#
# Entry shape: {"default": [keywords…], "tts": ["text-to-speech name"]}
# — either field may be absent (a locale may carry a tts-only or a
# default-only entry).
#
#   ruby tools/bake_annotations.rb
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
ANNOTATIONS_DIR = File.join(CLDR_CACHE_DIR, "cldr-json-#{CLDR_RELEASE}",
                            "cldr-annotations-full", "annotations")
DATA = File.expand_path("data/annotations", Dir.pwd)

raise "missing #{ANNOTATIONS_DIR} — extract the cldr-json zip into the cache" unless File.directory?(ANNOTATIONS_DIR)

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

# stale artifacts first (the locale set may have changed)
Dir.glob(File.join(DATA, "*.json")).each { |path| File.delete(path) }
Dir.glob(File.join(DATA, "*.bin")).each { |path| File.delete(path) }

manifest = {
  "cldr_release" => CLDR_RELEASE,
  "artifacts" => {},
  "baked" => {},
}

entry_count = 0
baked_locales.each do |locale|
  file = File.join(ANNOTATIONS_DIR, locale, "annotations.json")
  next unless File.file?(file)

  source = JSON.parse(File.read(file)).dig("annotations", "annotations")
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
  raise "empty annotations for #{locale}" if annotations.empty?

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

raise "no annotation locales baked" if manifest["artifacts"].empty?

File.write(File.join(DATA, "manifest.json"), JSON.pretty_generate(manifest) << "\n")

pkg_manifest["artifacts"] = pkg_manifest["artifacts"].reject { |k, _| k.start_with?("annotations/") }
pkg_manifest["artifacts"].merge!(manifest["artifacts"].transform_keys { |k| "annotations/#{k}" })
pkg_manifest["artifacts"]["annotations/manifest.json"] = {
  "sha256" => Digest::SHA256.file(File.join(DATA, "manifest.json")).hexdigest,
  "bytes" => File.size(File.join(DATA, "manifest.json")),
}
pkg_manifest["baked"] = (pkg_manifest["baked"] || {}).reject { |k, _| k.start_with?("annotations/") }
pkg_manifest["baked"].merge!(
  manifest["baked"].to_h do |name, entry|
    ["annotations/#{name}", entry.merge("source" => "annotations/#{entry['source']}")]
  end,
)
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked annotations: #{manifest['artifacts'].size} locales " \
     "(#{entry_count} entries, CLDR #{CLDR_RELEASE})"
