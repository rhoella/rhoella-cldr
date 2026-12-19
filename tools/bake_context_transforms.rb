# frozen_string_literal: true

# The context-transforms bake (rhoella/rhoella#256): the locale's
# capitalization transforms — cldr-misc-full contextTransforms.json's
# usage → context → transform map (titlecase-firstword / no-change)
# — sealed into the global data/context-transforms.json for the baked
# locales through the subtag ladder. A locale whose ladder carries no
# file (48 of the 96) gets the empty record {} — the locale is known,
# it declares no transforms. OFFLINE tooling like bake_cldr.rb: CI
# never re-bakes; it verifies the seal.
#
#   ruby tools/bake_context_transforms.rb
#
# After EVERY bake: ruby tools/bake_delta.rb [previous-tag] — the
# machine-readable delta vs the previous release; CI fails when the
# committed delta.json is stale.

require "digest"
require "json"
require_relative "cache_dir"

CLDR_RELEASE = ENV.fetch("CLDR_RELEASE", "49.0.0")
CLDR_CACHE_DIR = RhoellaCache.subdir("cldr", env_var: "CLDR_CACHE", legacy_dir: ".cldr-cache")
MISC_DIR = File.join(CLDR_CACHE_DIR, "cldr-json-#{CLDR_RELEASE}", "cldr-misc-full", "main")

raise "missing #{MISC_DIR} — extract the cldr-json zip into the cache" unless File.directory?(MISC_DIR)

def source_file(locale, file)
  parts = locale.split("-")
  until parts.empty?
    candidate = File.join(MISC_DIR, parts.join("-"), file)
    return candidate if File.file?(candidate)

    parts.pop
  end
  nil
end

def main_record(path)
  data = JSON.parse(File.read(path))
  language = data["main"].keys.first
  data["main"][language]
end

def snake_key(key)
  key.gsub(/([a-z0-9])([A-Z])/, '\1_\2').tr("-", "_").downcase
end

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
baked_locales = pkg_manifest["locales"]
raise "no baked locales in data/manifest.json" if baked_locales.empty?

locales = baked_locales.to_h do |locale|
  path = source_file(locale, "contextTransforms.json")
  raw = path ? main_record(path)["contextTransforms"] : nil
  record = (raw || {}).to_h do |usage, contexts|
    normalized = (contexts || {}).to_h { |context, value| [snake_key(context), value] }
    [snake_key(usage), normalized]
  end
  [locale, record]
end

path = File.expand_path("data/context-transforms.json", Dir.pwd)
File.write(path, JSON.generate("cldr_release" => CLDR_RELEASE, "locales" => locales) << "\n")

pkg_manifest["artifacts"]["context-transforms.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked context transforms: #{locales.size} locales " \
     "(#{locales.count { |_, rec| !rec.empty? }} with data, CLDR #{CLDR_RELEASE})"
