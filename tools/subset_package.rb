#!/usr/bin/env ruby
# frozen_string_literal: true

# subset_package.rb — write a locale/family subset of the sealed package
# (rhoella/rhoella-cldr#169): a complete, verifiable sealed package
# directory carrying only the artifacts the chosen locales and families
# need. Every copied seal entry is the source manifest's entry verbatim;
# the subset's own manifest.json is rebuilt from them, sorted by path —
# deterministic bytes: the same arguments produce a byte-identical tree.
#
#   ruby tools/subset_package.rb --src data --out DIR --locales en,ja[,zh-Hant] [--families a,b]
#   ruby tools/subset_package.rb --list-families [--src data]
#
# Selection:
#   * root-level artifacts (plural-rules.json, number-symbols.json, ...):
#     the family is the basename without .json; the whole singleton (it
#     carries every locale) is included when its family is chosen.
#   * locale-scoped artifacts <family>/<locale>.json (annotations,
#     annotations-derived, calendars, collation, currencies, date-fields,
#     date-formats, date-intervals, delimiters, display-names,
#     person-names, rbnf, time-zones, units): included when <locale> is
#     chosen. A named variant of a chosen locale (<locale>-u-..., e.g.
#     collation/de-u-co-phonebk.json with de) rides with its locale.
#   * family-level files under a locale directory — the family index
#     <family>/manifest.json and the locale-independent collation root
#     (collation/root.json) — are included whenever the family is.
#     Their bytes stay the full-family index/table (the subset's own
#     manifest.json is the authoritative inventory).
#   * a baked binary (the manifest's `baked` map) is included when its
#     `source` artifact is included.
#   * delta.json is excluded: it is the full package's release delta,
#     not a subset property.
#
# The subset's manifest.json carries exactly {cldr_release, locales,
# artifacts, baked}: locales is the chosen set in the source manifest's
# order, artifacts and baked are the copied entries sorted by path.
#
# Unknown locales or families are refused loudly (exit 1, naming them).
# The output directory must not exist or be empty — the tool never
# deletes files. After writing, the subset is verified by
# tools/verify_cldr.rb (seal, inventory, baked binaries, schemas) and a
# summary is printed; a failed verification exits 1.

require "fileutils"
require "json"
require "open3"
require "optparse"
require "rbconfig"

module SubsetPackage
  # Files under a locale-scoped family directory that are family-level,
  # not locale-scoped: the family index and the collation root table.
  FAMILY_FILES = %w[manifest root].freeze
  # Never part of a subset: the full package's release-delta report.
  EXCLUDED = %w[delta.json].freeze

  class Error < StandardError; end

  class << self
    def source_manifest(src)
      path = File.join(src, "manifest.json")
      raise Error, "#{src.inspect} carries no manifest.json — not a sealed package" unless File.file?(path)

      JSON.parse(File.read(path))
    end

    # family => :singleton (a root-level artifact family) or
    # :locale_scoped (a directory of <locale>.json artifacts).
    def families(manifest)
      out = {}
      manifest.fetch("artifacts").each_key do |path|
        next if EXCLUDED.include?(path)

        if path.include?("/")
          out[path.split("/", 2).first] = :locale_scoped
        else
          out[path.delete_suffix(".json")] = :singleton
        end
      end
      out.sort.to_h
    end

    # A named variant of a chosen locale (de-u-co-phonebk belongs to de).
    def locale_variant?(key, locales)
      locales.any? { |locale| key.start_with?("#{locale}-u-") }
    end

    # Returns [selected_artifacts, selected_baked]: sorted hashes of the
    # source manifest's entries, verbatim.
    def select(manifest, locales, families)
      selected = {}
      manifest.fetch("artifacts").each do |path, entry|
        next if EXCLUDED.include?(path)

        if path.include?("/")
          family, file = path.split("/", 2)
          next unless families.include?(family)

          key = file.delete_suffix(".json")
          selected[path] = entry if FAMILY_FILES.include?(key) ||
                                    locales.include?(key) || locale_variant?(key, locales)
        elsif families.include?(path.delete_suffix(".json"))
          selected[path] = entry
        end
      end
      selected = selected.sort.to_h
      baked = {}
      manifest.fetch("baked", {}).each do |path, entry|
        baked[path] = entry if selected.key?(entry["source"])
      end
      [selected, baked.sort.to_h]
    end

    def build(src, out, manifest, selected, baked, locales)
      src_abs = File.expand_path(src)
      out_abs = File.expand_path(out)
      raise Error, "--out must not be the source package directory (#{src})" if out_abs == src_abs
      if out_abs.start_with?("#{src_abs}/")
        raise Error, "--out #{out} is inside the source package (#{src}) — write the subset elsewhere"
      end

      if File.exist?(out_abs)
        raise Error, "--out #{out} exists and is not a directory" unless File.directory?(out_abs)
        unless Dir.children(out_abs).empty?
          raise Error, "--out #{out} is not empty — subset_package never deletes files; choose a fresh directory"
        end
      else
        FileUtils.mkdir_p(out_abs)
      end

      missing = (selected.keys + baked.keys).reject { |path| File.file?(File.join(src_abs, path)) }
      raise Error, "the source package is incomplete — missing: #{missing.join(', ')}" unless missing.empty?

      (selected.keys + baked.keys).each do |path|
        dest = File.join(out_abs, path)
        FileUtils.mkdir_p(File.dirname(dest))
        FileUtils.cp(File.join(src_abs, path), dest)
      end

      subset_manifest = {
        "cldr_release" => manifest.fetch("cldr_release"),
        "locales" => locales,
        "artifacts" => selected,
        "baked" => baked,
      }
      File.write(File.join(out_abs, "manifest.json"), JSON.pretty_generate(subset_manifest) << "\n")
      subset_manifest
    end

    # The existing gate, pointed at the subset directory.
    def verify(out)
      script = File.join(__dir__, "verify_cldr.rb")
      stdout, stderr, status = Open3.capture3(RbConfig.ruby, script, out)
      [status.success?, stdout + stderr]
    end

    def split_list(value, flag)
      list = value.to_s.split(",").map(&:strip).reject(&:empty?).uniq
      raise Error, "#{flag} is empty" if list.empty?

      list
    end
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    src = File.expand_path("../data", __dir__)
    out = nil
    locales_arg = nil
    families_arg = nil
    list_families = false
    parser = OptionParser.new do |o|
      o.banner = "usage: ruby tools/subset_package.rb --src data --out DIR --locales en,ja[,zh-Hant] [--families a,b]\n" \
                 "       ruby tools/subset_package.rb --list-families [--src data]"
      o.on("--src DIR", "the source sealed package directory (default: the repository's data/)") { |v| src = v }
      o.on("--out DIR", "the output directory (must not exist or be empty)") { |v| out = v }
      o.on("--locales LIST", "comma-separated locales to include, e.g. en,ja,zh-Hant") { |v| locales_arg = v }
      o.on("--families LIST", "comma-separated families to include (default: all)") { |v| families_arg = v }
      o.on("--list-families", "print every family name, one per line, and exit") { list_families = true }
      o.on("-h", "--help", "show this help") do
        puts o
        exit 0
      end
    end
    parser.parse!(ARGV)
    raise SubsetPackage::Error, "unexpected argument(s): #{ARGV.join(' ')}" unless ARGV.empty?

    src = File.expand_path(src)
    manifest = SubsetPackage.source_manifest(src)
    all_families = SubsetPackage.families(manifest)

    if list_families
      puts all_families.keys
      exit 0
    end

    raise SubsetPackage::Error, "--out DIR is required" if out.nil?
    raise SubsetPackage::Error, "--locales LIST is required (e.g. --locales en,ja)" if locales_arg.nil?

    requested_locales = SubsetPackage.split_list(locales_arg, "--locales")
    requested_families = families_arg.nil? ? all_families.keys : SubsetPackage.split_list(families_arg, "--families")

    known_locales = manifest.fetch("locales")
    unknown_locales = requested_locales - known_locales
    unless unknown_locales.empty?
      raise SubsetPackage::Error,
            "unknown locale(s): #{unknown_locales.join(', ')} — the source package carries " \
            "#{known_locales.size} locales; --locales takes them from the manifest's locales list " \
            "(e.g. #{known_locales.first(4).join(', ')}, ...)"
    end
    unknown_families = requested_families - all_families.keys
    unless unknown_families.empty?
      raise SubsetPackage::Error,
            "unknown family(ies): #{unknown_families.join(', ')} — known families: #{all_families.keys.join(', ')}"
    end

    # The chosen locales keep the source manifest's order (deterministic
    # regardless of the order they were typed in).
    chosen_locales = known_locales.select { |locale| requested_locales.include?(locale) }
    chosen_families = requested_families.sort
    selected, baked = SubsetPackage.select(manifest, chosen_locales, chosen_families)
    SubsetPackage.build(src, out, manifest, selected, baked, chosen_locales)

    ok, output = SubsetPackage.verify(out)
    $stderr.print(output)
    unless ok
      raise SubsetPackage::Error, "the written subset failed verification — left at #{out} for inspection"
    end

    artifact_bytes = selected.values.sum { |entry| entry["bytes"] }
    baked_bytes = baked.values.sum { |entry| entry["bytes"] }
    puts "subset: #{selected.size} artifacts (#{artifact_bytes} bytes) + #{baked.size} baked " \
         "(#{baked_bytes} bytes) — CLDR #{manifest.fetch('cldr_release')}, #{out}"
    puts "locales (#{chosen_locales.size}): #{chosen_locales.join(' ')}"
    puts "families (#{chosen_families.size}): #{chosen_families.join(' ')}"
    puts "verified: seal, inventory, baked binaries and schemas (tools/verify_cldr.rb)"
  rescue SubsetPackage::Error, OptionParser::ParseError => e
    warn "subset_package: #{e.message}"
    exit 1
  end
end
