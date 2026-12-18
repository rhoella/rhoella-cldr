# frozen_string_literal: true

# The BCP 47 keyword bake (rhoella/rhoella#242): the CLDR 49
# cldr-bcp47 keyword registry (cldr-bcp47/bcp47/*.json) — the -u- and
# -t- extension keywords (29 u keys, 8 t keys; 1,080 values), each with
# its description, optional alias/value_type/since/deprecated and the
# value table (description; optional alias/since/deprecated/preferred/
# iana/region). Sealed into the global data/bcp47-keywords.json.
# OFFLINE tooling like bake_cldr.rb: CI never re-bakes; it verifies the
# seal.
#
#   ruby tools/bake_bcp47_keywords.rb
#
# After EVERY bake: ruby tools/bake_delta.rb [previous-tag] — the
# machine-readable delta vs the previous release; CI fails when the
# committed delta.json is stale.

require "digest"
require "json"
require_relative "cache_dir"

CLDR_RELEASE = ENV.fetch("CLDR_RELEASE", "49.0.0")
CLDR_CACHE_DIR = RhoellaCache.subdir("cldr", env_var: "CLDR_CACHE", legacy_dir: ".cldr-cache")
BCP47_DIR = File.join(CLDR_CACHE_DIR, "cldr-json-#{CLDR_RELEASE}", "cldr-bcp47", "bcp47")

raise "missing #{BCP47_DIR} — extract the cldr-json zip into the cache" unless File.directory?(BCP47_DIR)

KEY_FIELDS = {
  "_description" => "description",
  "_alias" => "alias",
  "_valueType" => "value_type",
  "_since" => "since",
  "_deprecated" => "deprecated"
}.freeze
KEY_ORDER = %w[description alias value_type since deprecated].freeze
VALUE_FIELDS = {
  "_description" => "description",
  "_alias" => "alias",
  "_since" => "since",
  "_deprecated" => "deprecated",
  "_preferred" => "preferred",
  "_iana" => "iana",
  "_region" => "region"
}.freeze
VALUE_ORDER = %w[description alias since deprecated preferred iana region].freeze

keywords = {}

Dir.glob(File.join(BCP47_DIR, "*.json")).sort.each do |file|
  body = JSON.parse(File.read(file)).dig("keyword")
  raise "missing keyword in #{file}" unless body.is_a?(Hash)

  body.each do |extension, table|
    unless %w[u t].include?(extension)
      raise "unknown extension #{extension.inspect} in #{file}"
    end
    raise "malformed #{extension} table in #{file}" unless table.is_a?(Hash)

    keywords[extension] ||= {}
    table.each do |key, entry|
      if keywords[extension].key?(key)
        raise "duplicate keyword #{key.inspect} (#{extension})"
      end
      raise "malformed keyword #{key.inspect} in #{file}" unless entry.is_a?(Hash)

      record = {}
      values = {}
      entry.each do |field, value|
        if field.start_with?("_")
          target = KEY_FIELDS[field]
          raise "unknown keyword field #{field.inspect} for #{key} in #{file}" unless target

          record[target] = value
        else
          unless value.is_a?(Hash)
            raise "malformed value entry #{key}.#{field} in #{file}"
          end

          value_record = {}
          value.each do |value_field, value_value|
            target = VALUE_FIELDS[value_field]
            unless target
              raise "unknown value field #{value_field.inspect} for #{key}.#{field} in #{file}"
            end

            value_record[target] = value_value
          end
          unless value_record["description"].is_a?(String) && !value_record["description"].empty?
            raise "value #{key}.#{field} lacks a description in #{file}"
          end
          values[field] = VALUE_ORDER.to_h do |name|
            [name, value_record[name]]
          end.compact
        end
      end
      unless record["description"].is_a?(String) && !record["description"].empty?
        raise "keyword #{key} lacks a description in #{file}"
      end

      ordered = KEY_ORDER.to_h { |name| [name, record[name]] }.compact
      ordered["values"] = values.keys.sort.to_h { |name| [name, values[name]] }
      keywords[extension][key] = ordered
    end
  end
end

raise "no u keywords baked" unless keywords.key?("u") && !keywords["u"].empty?
raise "no t keywords baked" unless keywords.key?("t")

path = File.expand_path("data/bcp47-keywords.json", Dir.pwd)
File.write(
  path,
  JSON.generate(
    "cldr_release" => CLDR_RELEASE,
    "keywords" => %w[u t].to_h do |extension|
      [extension, keywords[extension].keys.sort.to_h { |key| [key, keywords[extension][key]] }]
    end
  ) << "\n"
)

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
pkg_manifest["artifacts"]["bcp47-keywords.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked bcp47 keywords: #{keywords['u'].size} u keys, #{keywords['t'].size} t keys, " \
     "#{keywords.values.sum { |table| table.values.sum { |entry| entry['values'].size } }} values (CLDR #{CLDR_RELEASE})"
