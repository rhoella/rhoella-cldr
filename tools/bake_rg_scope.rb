# frozen_string_literal: true

# The rgScope bake (rhoella/rhoella#261): the CLDR regional-grouping
# scope table — the 16 <rgPath> XPath declarations from the CLDR
# repository's common/supplemental/rgScope.xml (a supplemental that is
# NOT projected into cldr-json; a new XML source path) — sealed into the
# global data/rg-scope.json as the ordered path list. OFFLINE tooling
# like bake_cldr.rb: CI never re-bakes; it verifies the seal.
#
#   ruby tools/bake_rg_scope.rb
#
# Source: the CLDR release-49 tree's rgScope.xml, fetched once into the
# cache (curl the URL below). After EVERY bake: ruby tools/bake_delta.rb
# [previous-tag] — the machine-readable delta vs the previous release;
# CI fails when the committed delta.json is stale.

require "cgi"
require "digest"
require "json"
require_relative "cache_dir"

CLDR_RELEASE = ENV.fetch("CLDR_RELEASE", "49.0.0")
CLDR_CACHE_DIR = RhoellaCache.subdir("cldr", env_var: "CLDR_CACHE", legacy_dir: ".cldr-cache")
SOURCE = File.join(CLDR_CACHE_DIR, "rgScope-#{CLDR_RELEASE}.xml")
SOURCE_URL = "https://raw.githubusercontent.com/unicode-org/cldr/" \
             "release-#{CLDR_RELEASE.split('.').first}/common/supplemental/rgScope.xml"

unless File.file?(SOURCE)
  raise "missing #{SOURCE} — fetch it once (curl #{SOURCE_URL}) and keep it in the cache; CI never downloads"
end

raw = File.read(SOURCE)
paths = raw.scan(/<rgPath\s+path="([^"]+)"/).flatten.map { |path| CGI.unescapeHTML(path) }
raise "no rgPath entries in #{SOURCE}" if paths.empty?

path = File.expand_path("data/rg-scope.json", Dir.pwd)
File.write(path, JSON.generate("cldr_release" => CLDR_RELEASE, "paths" => paths) << "\n")

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
pkg_manifest["artifacts"]["rg-scope.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked rg scope: #{paths.size} paths (CLDR #{CLDR_RELEASE})"
