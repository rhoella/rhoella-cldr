# frozen_string_literal: true

# The CLDR "common" XML source reader (rhoella/rhoella#442, #445): the
# CLDR repository's common/ XML tree (common/segments/*.xml,
# common/transforms/*.xml, common/supplemental/units.xml) is not
# projected into cldr-json, so the bake tools read it from the release's
# cldr-common archive kept in the offline cache:
#
#   cldr-common-49.1.zip   (https://unicode.org/Public/cldr/49.1/cldr-common-49.1.zip)
#
# or the same archive extracted:
#
#   <CLDR_CACHE>/cldr-common-49.1/common/...
#   <CLDR_CACHE>/cldr-common-49/common/...
#   <CLDR_CACHE>/common/...                  (zip extracted straight into the cache)
#   <COLLATION_CACHE>/common/...             (bake-repro extracts the zip there)
#
# The cache is resolved through RhoellaCache (CLDR_CACHE / COLLATION_CACHE
# env overrides, the repo's .cldr-cache/.collation-work legacy dirs, or
# the cross-platform user cache). Tools are OFFLINE like bake_cldr.rb:
# CI never downloads; a missing source raises the fetch hint.

require "open3"
require_relative "cache_dir"

module CldrCommonSource
  module_function

  def cldr_release
    ENV.fetch("CLDR_RELEASE", "49.1.0")
  end

  def major
    cldr_release.split(".").first
  end

  def cldr_cache_dir
    RhoellaCache.subdir("cldr", env_var: "CLDR_CACHE", legacy_dir: ".cldr-cache")
  end

  def collation_cache_dir
    RhoellaCache.subdir("collation", env_var: "COLLATION_CACHE", legacy_dir: ".collation-work")
  end

  # Directories that may hold an extracted common/ tree, in priority order.
  def tree_roots
    [
      File.join(cldr_cache_dir, "cldr-common-#{cldr_release}"),
      File.join(cldr_cache_dir, "cldr-common-#{major}.1"),
      File.join(cldr_cache_dir, "cldr-common-#{major}"),
      cldr_cache_dir,
      collation_cache_dir,
    ].uniq
  end

  # The cached cldr-common archive (49.1 first, then the 49.0 archive).
  def zip_path
    [
      File.join(cldr_cache_dir, "cldr-common-#{major}.1.zip"),
      File.join(cldr_cache_dir, "cldr-common-#{major}.zip"),
    ].find { |path| File.file?(path) }
  end

  def fetch_hint(rel)
    zip = File.join(cldr_cache_dir, "cldr-common-#{major}.1.zip")
    url = "https://unicode.org/Public/cldr/#{major}.1/cldr-common-#{major}.1.zip"
    "missing CLDR common XML #{rel.inspect} — fetch the CLDR #{major}.1 common archive " \
      "(curl -sL -o #{zip} #{url}) and keep it in the cache (or extract it under " \
      "#{File.join(cldr_cache_dir, "cldr-common-#{major}.1")}); CI never downloads"
  end

  # Read one file of the CLDR common tree, e.g. read("common/segments/root.xml").
  def read(rel)
    tree_roots.each do |root|
      path = File.join(root, rel)
      return File.read(path) if File.file?(path)
    end

    zip = zip_path
    if zip
      out, err, status = Open3.capture3("unzip", "-p", zip, rel)
      return out if status.success? && !out.empty?

      raise "#{rel.inspect} is not in #{zip}#{err.strip.empty? ? '' : " (#{err.strip})"}"
    end

    raise fetch_hint(rel)
  end

  # List the files of the CLDR common tree matching a glob pattern, e.g.
  # glob("common/transforms/*.xml") → sorted relative paths.
  def glob(pattern)
    tree_roots.each do |root|
      hits = Dir.glob(File.join(root, pattern)).map { |path| path.delete_prefix("#{root}/") }
      return hits.sort unless hits.empty?
    end

    zip = zip_path
    if zip
      out, _err, status = Open3.capture3("unzip", "-Z1", zip, pattern)
      return out.lines.map(&:chomp).sort if status.success? && !out.strip.empty?
    end

    raise fetch_hint(pattern)
  end
end
