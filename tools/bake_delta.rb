# frozen_string_literal: true

# The bake delta (rhoella#33): data changes are BEHAVIOUR changes for
# every consumer whose fallback depends on the baked set — so the
# package carries a machine-readable delta against the previous
# release, and the release notes render it. CI re-runs this script and
# fails when the committed delta.json is stale: the delta cannot be
# forgotten.
#
#   ruby tools/bake_delta.rb [previous-tag]   # default: the latest v* tag
#
# The previous seal is read from the tag's data/manifest.json; the
# current seal from the working tree. The delta covers the locale set
# and every artifact (added / removed / content-changed by sha256).

require "digest"
require "json"

REPO = File.expand_path("..", __dir__)
DATA = File.join(REPO, "data")

def manifest_at(ref)
  if ref
    json = `git -C #{REPO} show #{ref}:data/manifest.json`
    raise "no data/manifest.json at #{ref.inspect}" unless $?.success?

    JSON.parse(json)
  else
    JSON.parse(File.read(File.join(DATA, "manifest.json")))
  end
end

def previous_tag
  tag = `git -C #{REPO} describe --tags --abbrev=0 --match 'v*' 2>/dev/null`.strip
  tag.empty? ? nil : tag
end

# The base ref is STICKY: the committed delta.json's "from" wins until
# the baker advances it explicitly (ruby tools/bake_delta.rb v0.2.N at
# the next bake) — otherwise every new release tag would flip the base
# and flag unchanged data as stale.
def committed_from
  path = File.join(DATA, "delta.json")
  JSON.parse(File.read(path))["from"] if File.exist?(path)
rescue JSON::ParserError
  nil
end

prev_ref = ARGV[0] || committed_from || previous_tag
current = manifest_at(nil)
previous = prev_ref ? manifest_at(prev_ref) : { "locales" => [], "artifacts" => {} }

locale_delta = {
  "added" => (current["locales"] - previous["locales"]).sort,
  "removed" => (previous["locales"] - current["locales"]).sort,
}

artifacts = { "added" => [], "removed" => [], "changed" => [] }
current["artifacts"].each do |path, entry|
  next if path == "delta.json" # the report itself, not a behaviour delta

  prev = previous["artifacts"][path]
  if prev.nil?
    artifacts["added"] << path
  elsif prev["sha256"] != entry["sha256"]
    artifacts["changed"] << path
  end
end
previous["artifacts"].each_key do |path|
  artifacts["removed"] << path unless current["artifacts"].key?(path)
end
artifacts.each_value(&:sort!)

delta = {
  "schema" => 1,
  "from" => prev_ref,
  "to" => File.read(File.join(REPO, "lib/rhoella/cldr/version.rb"))[/VERSION = "(.+)"/, 1],
  "locales" => locale_delta,
  "artifacts" => artifacts,
}

path = File.join(DATA, "delta.json")
File.write(path, JSON.pretty_generate(delta) << "\n")

# the delta is itself a sealed artifact
current["artifacts"]["delta.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
# Canonical artifact order: the manifest is written with its artifacts
# sorted by path, so a full re-bake (tools/bake_all.rb) reproduces the
# committed seal byte for byte regardless of tool order.
current["artifacts"] = current["artifacts"].sort.to_h
File.write(File.join(DATA, "manifest.json"), JSON.pretty_generate(current) << "\n")

puts "delta vs #{prev_ref.inspect}: locales +#{locale_delta['added'].size} " \
     "-#{locale_delta['removed'].size}; artifacts +#{artifacts['added'].size} " \
     "-#{artifacts['removed'].size} ~#{artifacts['changed'].size} (sealed as delta.json)"
