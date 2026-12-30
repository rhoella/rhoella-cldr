# frozen_string_literal: true

# Bakes the json-tree-v1 binaries for the nested CLDR families
# (rhoella/rhoella#440): units, display-names, currencies, time-zones,
# calendars, rbnf and the single-file subdivision-names.json. Reads the
# sealed JSON sources, writes <path>.bin beside each, seals them in the
# family manifests' (where one exists) and the package manifest's
# `baked` map, and refreshes the package manifest's seals of the family
# manifests themselves. Offline and deterministic:
#
#   ruby tools/bake_json_trees.rb

require "digest"
require "json"
require_relative "json_tree_bin"

ROOT = File.expand_path("..", __dir__)
DATA = File.join(ROOT, "data")
FAMILIES = %w[units display-names currencies time-zones calendars rbnf].freeze
SINGLE_FILES = %w[subdivision-names.json].freeze

pkg_path = File.join(DATA, "manifest.json")
pkg = JSON.parse(File.read(pkg_path))
release = pkg["cldr_release"]
pkg["baked"] ||= {}

entries_written = 0

FAMILIES.each do |family|
  fam_rel = "#{family}/manifest.json"
  fam_path = File.join(DATA, fam_rel)
  fam = File.exist?(fam_path) ? JSON.parse(File.read(fam_path)) : nil
  fam["baked"] ||= {} if fam
  family_keys = pkg["artifacts"].keys
                     .grep(%r{\A#{Regexp.escape(family)}/[^/]+\.json\z})
                     .reject { |k| k == fam_rel }
                     .sort
  family_keys.each do |source_rel|
    value = JSON.parse(File.read(File.join(DATA, source_rel)))
    bin = JsonTreeBin.build(release: release, value: value)
    raise "round-trip mismatch for #{source_rel}" unless JsonTreeBin.decode(bin) == value

    bin_rel = source_rel.sub(/\.json\z/, ".bin")
    File.binwrite(File.join(DATA, bin_rel), bin)
    sealed = {
      "sha256" => Digest::SHA256.hexdigest(bin),
      "bytes" => bin.bytesize,
      "source" => fam ? File.basename(source_rel) : source_rel,
      "format" => JsonTreeBin::FORMAT,
    }
    fam["baked"][File.basename(bin_rel)] = sealed if fam
    pkg["baked"][bin_rel] = sealed.merge("source" => source_rel)
    entries_written += 1
  end
  next unless fam

  File.write(fam_path, JSON.pretty_generate(fam) << "\n")
  text = File.binread(fam_path)
  pkg["artifacts"][fam_rel] = { "sha256" => Digest::SHA256.hexdigest(text), "bytes" => text.bytesize }
end

SINGLE_FILES.each do |source_rel|
  value = JSON.parse(File.read(File.join(DATA, source_rel)))
  bin = JsonTreeBin.build(release: release, value: value)
  raise "round-trip mismatch for #{source_rel}" unless JsonTreeBin.decode(bin) == value

  bin_rel = source_rel.sub(/\.json\z/, ".bin")
  File.binwrite(File.join(DATA, bin_rel), bin)
  pkg["baked"][bin_rel] = {
    "sha256" => Digest::SHA256.hexdigest(bin),
    "bytes" => bin.bytesize,
    "source" => source_rel,
    "format" => JsonTreeBin::FORMAT,
  }
  entries_written += 1
end

pkg["artifacts"] = pkg["artifacts"].sort.to_h
File.write(pkg_path, JSON.pretty_generate(pkg) << "\n")
puts "baked json trees: #{entries_written} binaries, #{pkg['baked'].size} baked entries"
