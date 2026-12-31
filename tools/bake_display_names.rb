# frozen_string_literal: true

# The display-names bake (rhoella#39): per-locale language / script /
# territory display names from CLDR 49 cldr-localenames-full, sealed
# into data/display-names/<locale>.json. OFFLINE tooling like
# bake_cldr.rb: CI never re-bakes; it verifies the seal.
#
#   ruby tools/bake_display_names.rb
#
# After EVERY bake: ruby tools/bake_delta.rb [previous-tag] — the
# machine-readable delta vs the previous release; CI fails when the
# committed delta.json is stale.

require "digest"
require "fileutils"
require "json"
require_relative "cache_dir"

CLDR_RELEASE = ENV.fetch("CLDR_RELEASE", "49.1.0")
CLDR_CACHE_DIR = RhoellaCache.subdir("cldr", env_var: "CLDR_CACHE", legacy_dir: ".cldr-cache")
NAMES_DIR = File.join(CLDR_CACHE_DIR, "cldr-json-#{CLDR_RELEASE}", "cldr-localenames-full", "main")
MISC_DIR = File.join(CLDR_CACHE_DIR, "cldr-json-#{CLDR_RELEASE}", "cldr-misc-full", "main")
DATA = File.expand_path("data/display-names", Dir.pwd)

raise "missing #{NAMES_DIR} — extract the cldr-json zip into the cache" unless File.directory?(NAMES_DIR)
raise "missing #{MISC_DIR} — extract the cldr-json zip into the cache" unless File.directory?(MISC_DIR)

def write_sealed(name, payload)
  FileUtils.mkdir_p(DATA)
  path = File.join(DATA, name)
  File.write(path, JSON.generate(payload) << "\n")
  { "sha256" => Digest::SHA256.file(path).hexdigest, "bytes" => File.size(path) }
end

# The locale's localenames directory through the subtag ladder
# (en-US -> en; zh-Hant-TW -> zh-Hant -> zh); nil when absent.
def source_dir(locale)
  parts = locale.split("-")
  until parts.empty?
    candidate = File.join(NAMES_DIR, parts.join("-"))
    return candidate if File.directory?(candidate)

    parts.pop
  end
  nil
end

def display_names(kind, from_dir)
  file = File.join(from_dir, "#{kind}.json")
  return {} unless File.file?(file)

  locale_key = File.basename(from_dir)
  JSON.parse(File.read(file)).dig("main", locale_key, "localeDisplayNames", kind) || {}
end

# The CLDR nested-bracket replacement (rhoella/rhoella-cldr#176):
# characters.json's nestedBracketReplacement map — when a display name
# is composed with a part that itself carries parentheses, the inner
# pair switches to the replacement ("(" → "[", full-width "（" → "［",
# and back) so "birmanês (Mianmar [Birmânia])" composes unambiguously.
# Read from the locale's cldr-misc directory through the subtag ladder.
def nested_bracket_replacement(locale)
  parts = locale.split("-")
  dir = nil
  until parts.empty?
    candidate = File.join(MISC_DIR, parts.join("-"))
    if File.directory?(candidate)
      dir = candidate
      break
    end
    parts.pop
  end
  return {} unless dir

  file = File.join(dir, "characters.json")
  return {} unless File.file?(file)

  chars = JSON.parse(File.read(file)).dig("main", File.basename(dir), "characters") || {}
  replacement = chars["nestedBracketReplacement"]
  replacement.is_a?(Hash) ? replacement : {}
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
  dir = source_dir(locale)
  raise "no localenames data for #{locale} (or its parents)" unless dir

  # The setting vocabulary (rhoella/rhoella#171): the BCP 47 extension
  # KEYS ("calendar" → "Calendar"), the per-key VALUES ("calendar" →
  # {"buddhist" → "Buddhist Calendar"}) with CLDR's "_core" alt sub-maps
  # stripped (the plain names carry the display form — the same
  # plain-key discipline as the eras), and the code patterns
  # ("language" → "Language: {0}" — the {0} stays the host's to fill).
  # keys/types/codePatterns live in localeDisplayNames.json (not the
  # per-table files the languages/scripts/territories helper reads).
  ldn_file = File.join(dir, "localeDisplayNames.json")
  ldn = File.file?(ldn_file) ? JSON.parse(File.read(ldn_file)).dig("main", File.basename(dir), "localeDisplayNames") || {} : {}
  keys = ldn["keys"] || {}
  types = (ldn["types"] || {}).transform_values do |values|
    values.reject { |value, _| value == "_core" }
  end
  code_patterns = (ldn["codePatterns"] || {}).transform_keys do |k|
    k == "languageCode" ? "language" : k == "scriptCode" ? "script" : k == "territoryCode" ? "territory" : k
  end
  # The locale display pattern (rhoella/rhoella#437): how a base name
  # composes with a region/script ("English (United States)"), with a
  # second qualifier ("English (United States, Latin)") and a key with
  # its type ("calendar: Buddhist Calendar") — the {0}/{1} placeholders
  # stay the host's to fill, like code_patterns.
  ldp = ldn["localeDisplayPattern"] || {}
  raise "missing localeDisplayPattern for #{locale}" unless ldp["localePattern"] && ldp["localeSeparator"] && ldp["localeKeyTypePattern"]

  payload = {
    "locale" => locale,
    "inherited_from" => File.basename(dir),
    "languages" => display_names("languages", dir),
    "scripts" => display_names("scripts", dir),
    "territories" => display_names("territories", dir),
    "keys" => keys,
    "types" => types,
    "code_patterns" => code_patterns,
    "locale_display_pattern" => {
      "locale_pattern" => ldp["localePattern"],
      "locale_separator" => ldp["localeSeparator"],
      "locale_key_type_pattern" => ldp["localeKeyTypePattern"],
    },
    "nested_bracket_replacement" => nested_bracket_replacement(locale),
  }
  manifest["artifacts"]["#{locale}.json"] = write_sealed("#{locale}.json", payload)
end

File.write(File.join(DATA, "manifest.json"), JSON.pretty_generate(manifest) << "\n")

# seal the display-names artifacts into the package manifest
pkg_manifest["artifacts"] = pkg_manifest["artifacts"].reject { |k, _| k.start_with?("display-names/") }
pkg_manifest["artifacts"].merge!(manifest["artifacts"].transform_keys { |k| "display-names/#{k}" })
pkg_manifest["artifacts"]["display-names/manifest.json"] = {
  "sha256" => Digest::SHA256.file(File.join(DATA, "manifest.json")).hexdigest,
  "bytes" => File.size(File.join(DATA, "manifest.json")),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked display names: #{baked_locales.size} locales " \
     "(#{manifest['artifacts'].size - 1} sealed artifacts, CLDR #{CLDR_RELEASE})"
