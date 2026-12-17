# frozen_string_literal: true

# The likely-subtags bake (rhoella/rhoella#209): the CLDR likely-subtags
# table from CLDR 49 cldr-core supplemental likelySubtags.json — 7,868
# partial locale ids mapped to their most likely full
# lang-Script-Region form (en → en-Latn-US, zh-TW → zh-Hant-TW,
# und-Arab-AF → fa-Arab-AF), the table behind TR35's Add Likely Subtags
# (maximize) and Remove Likely Subtags (minimize) operations. Sealed
# into the global data/likely-subtags.json. OFFLINE tooling like
# bake_cldr.rb: CI never re-bakes; it verifies the seal.
#
#   ruby tools/bake_likely_subtags.rb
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
SOURCE = File.join(TREE, "cldr-core", "supplemental", "likelySubtags.json")

raise "missing #{SOURCE} — extract the cldr-json zip into the cache" unless File.file?(SOURCE)

source = JSON.parse(File.read(SOURCE)).dig("supplemental", "likelySubtags")
raise "missing supplemental.likelySubtags in #{SOURCE}" unless source.is_a?(Hash) && !source.empty?

# Every entry: a well-formed partial locale id key (language, optional
# script and region) to a lang-Script-Region value.
source.each do |locale, target|
  unless locale.is_a?(String) &&
         locale.match?(/\A[a-z]{2,3}(-[A-Z][a-z]{3})?(-([A-Z]{2}|[0-9]{3}))?\z/) &&
         locale.split("-").size <= 3
    raise "malformed likely-subtags key #{locale.inspect}"
  end
  parts = target.to_s.split("-")
  unless target.is_a?(String) && parts.size == 3 &&
         parts[1].match?(/\A[A-Z][a-z]{3}\z/) &&
         parts[2].match?(/\A([A-Z]{2}|[0-9]{3})\z/)
    raise "malformed likely-subtags value #{locale.inspect} → #{target.inspect}"
  end
end

path = File.expand_path("data/likely-subtags.json", Dir.pwd)
File.write(
  path,
  JSON.generate(
    "cldr_release" => CLDR_RELEASE,
    "likely_subtags" => source.keys.sort.to_h { |key| [key, source[key]] }
  ) << "\n"
)

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
pkg_manifest["artifacts"]["likely-subtags.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked likely subtags: #{source.size} entries (CLDR #{CLDR_RELEASE})"
