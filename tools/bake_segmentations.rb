# frozen_string_literal: true

# The segmentations bake (rhoella/rhoella#249): the CLDR 49
# cldr-segments-full segmentation metadata — per locale the
# SentenceBreak `standard` suppression lists (abbreviations that do not
# end a sentence), the `variables` and the `segment_rules` for the
# break types (SentenceBreak, LineBreak, WordBreak, GraphemeClusterBreak).
# Sealed into the global data/segmentations.json. OFFLINE tooling like
# bake_cldr.rb: CI never re-bakes; it verifies the seal.
#
#   ruby tools/bake_segmentations.rb
#
# After EVERY bake: ruby tools/bake_delta.rb [previous-tag] — the
# machine-readable delta vs the previous release; CI fails when the
# committed delta.json is stale.

require "digest"
require "json"
require_relative "cache_dir"

CLDR_RELEASE = ENV.fetch("CLDR_RELEASE", "49.0.0")
CLDR_CACHE_DIR = RhoellaCache.subdir("cldr", env_var: "CLDR_CACHE", legacy_dir: ".cldr-cache")
SEGMENTS_DIR = File.join(CLDR_CACHE_DIR, "cldr-json-#{CLDR_RELEASE}", "cldr-segments-full", "segments")

raise "missing #{SEGMENTS_DIR} — extract the cldr-json zip into the cache" unless File.directory?(SEGMENTS_DIR)

locales = {}

Dir.children(SEGMENTS_DIR).sort.each do |locale|
  file = File.join(SEGMENTS_DIR, locale, "suppressions.json")
  next unless File.file?(file)

  segmentations = JSON.parse(File.read(file)).dig("segments", "segmentations")
  next unless segmentations.is_a?(Hash) && !segmentations.empty?

  record = {}
  segmentations.keys.sort.each do |break_type|
    kinds = segmentations[break_type]
    raise "malformed segmentations for #{locale}/#{break_type}" unless kinds.is_a?(Hash)

    entry = {}
    kinds.each do |kind, value|
      case kind
      when "standard"
        unless value.is_a?(Array) &&
               value.all? { |item| item.is_a?(Hash) && item.keys == ["suppression"] &&
                                  item["suppression"].is_a?(String) }
          raise "malformed standard suppressions for #{locale}/#{break_type}"
        end
        entry["standard"] = value.map { |item| item["suppression"] }
      when "variables"
        unless value.is_a?(Array) &&
               value.all? { |item| item.is_a?(Hash) && item.size == 1 &&
                                  item.values.first.is_a?(String) }
          raise "malformed variables for #{locale}/#{break_type}"
        end
        entry["variables"] = value
      when "segmentRules"
        unless value.is_a?(Hash) && value.values.all? { |rule| rule.is_a?(String) }
          raise "malformed segmentRules for #{locale}/#{break_type}"
        end
        entry["segment_rules"] = value.keys.sort.to_h { |rule| [rule, value[rule]] }
      else
        raise "unknown segmentation kind #{kind.inspect} for #{locale}/#{break_type}"
      end
    end
    record[break_type] = entry
  end
  locales[locale] = record
end

raise "no segmentations baked" if locales.empty?

path = File.expand_path("data/segmentations.json", Dir.pwd)
File.write(
  path,
  JSON.generate("cldr_release" => CLDR_RELEASE, "locales" => locales) << "\n"
)

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
pkg_manifest["artifacts"]["segmentations.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked segmentations: #{locales.size} locales (CLDR #{CLDR_RELEASE})"
