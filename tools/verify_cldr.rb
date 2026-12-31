# frozen_string_literal: true

# The rhoella-cldr package gate: pure stdlib, no engine dependency.
#
#   ruby tools/verify_cldr.rb [DIR]   # what CI runs: no DIR → the repo's data/ tree
#
# Three checks, for the repository's data/ tree and for any sealed
# package directory given as DIR (a locale/family subset written by
# tools/subset_package.rb included):
#
#   1. THE SEAL — every manifest artifact's sha256 and byte size match
#      the file on disk.
#   2. THE INVENTORY — the disk matches the manifest exactly (no
#      unmanifested files, none missing), every baked binary matches its
#      seal, byte size, source membership and format magic/version.
#   3. THE SCHEMA — every sealed artifact structurally validates against
#      its family's JSON Schema in schemas/ (tools/schema_check.rb).
#
# The full-package coherence invariants — every locale carries its
# calendar, rbnf, display-names and units artifacts; the RBNF-absent
# locale set is exactly bo/eu/gl/nb/xh/zu; the root singletons that
# carry every locale (number-symbols.json) cover the manifest's locales;
# every family schema is referenced — apply to the repository's own
# data/ (no DIR, or DIR resolving to it). A subset directory is checked
# for coherence within the families it carries: a family's artifacts
# must cover exactly the subset's locales, a root singleton must cover
# them (a superset is the full table), and rbnf may be absent only for
# the locales CLDR has no RBNF data for.
#
# Engine-mediated verification (the checksum-verifying loader in rhoella
# exercising every read) runs in rhoella's own suite and CI; the
# twitter_cldr equivalence oracle runs there too (tools/verify_cldr.rb
# in the rhoella monorepo — the engine is what drives the comparison,
# so the oracle belongs with the engine, not with the data).

require "digest"
require "json"
require_relative "uca_root_bin"
require_relative "annotation_map_bin"
require_relative "json_tree_bin"
require_relative "schema_check"

module VerifyCldr
  # The locales CLDR 49 carries no RBNF data for (SPELLOUT fails loudly
  # there; the symbol/calendar surface still serves).
  RBNF_ABSENT = %w[bo eu gl nb xh zu].freeze

  BAKED_FORMATS = {
    UcaRootBin::FORMAT => [UcaRootBin::MAGIC, UcaRootBin::VERSION],
    AnnotationMapBin::FORMAT => [AnnotationMapBin::MAGIC, AnnotationMapBin::VERSION],
    JsonTreeBin::FORMAT => [JsonTreeBin::MAGIC, JsonTreeBin::VERSION],
  }.freeze

  class << self
    # Returns the failure strings (empty when the package verifies).
    def run(data_dir, subset: false)
      manifest = JSON.parse(File.read(File.join(data_dir, "manifest.json")))
      failures = []
      check_seal(data_dir, manifest, failures)
      check_inventory(data_dir, manifest, failures)
      check_baked(data_dir, manifest, failures)
      check_coherence(manifest, failures, subset: subset)
      check_number_symbols(data_dir, manifest, failures, subset: subset)
      failures.concat(SchemaCheck.run(data_dir, SchemaCheck::SCHEMA_DIR, strict_families: !subset))
      failures
    end

    # 1. The seal: every manifest entry matches its file.
    def check_seal(data_dir, manifest, failures)
      manifest.fetch("artifacts").each do |path, entry|
        full = File.join(data_dir, path)
        unless File.file?(full)
          failures << "manifest lists #{path.inspect}, but the file does not exist"
          next
        end
        actual = Digest::SHA256.file(full).hexdigest
        if actual != entry["sha256"]
          failures << "checksum mismatch for #{path.inspect}: manifest #{entry['sha256']}, " \
                      "disk #{actual} — the sealed package was modified; re-run tools/bake_cldr.rb " \
                      "or revert the artifact"
        end
        size = File.size(full)
        next if size == entry["bytes"]

        failures << "byte size mismatch for #{path.inspect}: manifest #{entry['bytes']}, disk #{size}"
      end
    end

    # 2. The inventory: the disk matches the manifest exactly.
    def check_inventory(data_dir, manifest, failures)
      on_disk = Dir.glob("**/*.json", base: data_dir).reject { |path| path == "manifest.json" }.sort
      manifested = manifest.fetch("artifacts").keys.sort
      (on_disk - manifested).each do |path|
        failures << "#{path.inspect} exists on disk but is not in the manifest (unsealed artifact)"
      end
      (manifested - on_disk).each do |path|
        failures << "#{path.inspect} is in the manifest but missing on disk"
      end
    end

    # 2b. The baked binary artifacts (rhoella/rhoella#398): each entry in
    #     the manifest's `baked` map seals a binary beside its JSON
    #     source — sha256, byte size, the source artifact listed, and the
    #     format magic/version at the head of the file.
    def check_baked(data_dir, manifest, failures)
      baked = manifest["baked"] || {}
      baked.each do |path, entry|
        full = File.join(data_dir, path)
        unless File.file?(full)
          failures << "manifest seals baked #{path.inspect}, but the file does not exist"
          next
        end
        actual = Digest::SHA256.file(full).hexdigest
        if actual != entry["sha256"]
          failures << "baked checksum mismatch for #{path.inspect}: manifest #{entry['sha256']}, disk #{actual}"
        end
        size = File.size(full)
        if size != entry["bytes"]
          failures << "baked byte size mismatch for #{path.inspect}: manifest #{entry['bytes']}, disk #{size}"
        end
        unless manifest.fetch("artifacts").key?(entry["source"])
          failures << "baked #{path.inspect} names source #{entry['source'].inspect}, " \
                      "which is not a sealed artifact"
        end
        magic, version = BAKED_FORMATS[entry["format"]]
        if magic.nil?
          failures << "baked #{path.inspect} has unknown format #{entry['format'].inspect}"
        else
          head = File.binread(full, 5).to_s
          unless head.bytesize >= 5 && head[0, 4] == magic && head.getbyte(4) == version
            failures << "baked #{path.inspect} does not start with #{magic.inspect}/v#{version}"
          end
        end
      end
      on_disk_bin = Dir.glob("**/*.bin", base: data_dir).sort
      (on_disk_bin - baked.keys.sort).each do |path|
        failures << "#{path.inspect} exists on disk but is not sealed under the manifest's baked map"
      end
      (baked.keys.sort - on_disk_bin).each do |path|
        failures << "baked #{path.inspect} is sealed but missing on disk"
      end
    end

    # 3. Coherence: in the full package every baked locale carries its
    #    calendar, rbnf, display-names and units artifacts and the
    #    artifact sets agree with the locale list. A subset directory is
    #    checked for the families it carries; rbnf is optional per locale
    #    in both modes (CLDR 49 carries no RBNF for bo, eu, gl, nb, xh,
    #    zu — the loader fails loudly there; the symbol/calendar surface
    #    still serves).
    def check_coherence(manifest, failures, subset:)
      artifacts = manifest.fetch("artifacts")
      locales = manifest.fetch("locales")
      carries = ->(family) { artifacts.keys.any? { |path| path.start_with?("#{family}/") } }
      sorted_locales = locales.sort

      if !subset || carries.call("calendars")
        locales.each do |locale|
          path = "calendars/#{locale}.json"
          failures << "locale #{locale.inspect} has no #{path.inspect} artifact" unless artifacts.key?(path)
        end
        cal = artifacts.keys.grep(%r{\Acalendars/(.+)\.json\z}) { Regexp.last_match(1) }.sort
        unless cal == sorted_locales
          failures << "calendars/ artifacts cover #{cal.inspect}, manifest locales are #{sorted_locales}"
        end
      end

      if !subset || carries.call("rbnf")
        rbnf_locales = artifacts.keys.grep(%r{\Arbnf/(.+)\.json\z}) { Regexp.last_match(1) }.sort
        missing_rbnf = sorted_locales - rbnf_locales
        bad = if subset
                !(missing_rbnf - RBNF_ABSENT).empty?
              else
                !missing_rbnf.empty? && missing_rbnf != RBNF_ABSENT
              end
        failures << "rbnf/ artifacts do not cover #{missing_rbnf.inspect} (no CLDR RBNF data)" if bad
      end

      if !subset || carries.call("display-names")
        display_locales = artifacts.keys.grep(%r{\Adisplay-names/(.+)\.json\z}) { Regexp.last_match(1) }
                                    .reject { |key| key == "manifest" }.sort
        unless display_locales == sorted_locales
          failures << "display-names/ artifacts cover #{display_locales.inspect}, manifest locales are #{sorted_locales}"
        end
      end

      if !subset || carries.call("units")
        unit_locales = artifacts.keys.grep(%r{\Aunits/(.+)\.json\z}) { Regexp.last_match(1) }
                                    .reject { |key| key == "manifest" }.sort
        unless unit_locales == sorted_locales
          failures << "units/ artifacts cover #{unit_locales.inspect}, manifest locales are #{sorted_locales}"
        end
      end
    end

    # 4. Coherence: the number-symbols artifact carries the baked locale
    #    set (the plurimath migration reads its symbols from here). The
    #    singleton is the whole locale table: the full package requires
    #    exactly its locales, a subset that carries it requires it to
    #    cover the subset's locales.
    def check_number_symbols(data_dir, manifest, failures, subset:)
      artifacts = manifest.fetch("artifacts")
      locales = manifest.fetch("locales")
      unless artifacts.key?("number-symbols.json")
        failures << "the manifest seals no \"number-symbols.json\" artifact" unless subset
        return
      end
      baked = JSON.parse(File.read(File.join(data_dir, "number-symbols.json")))["locales"].keys.sort
      covered = subset ? (locales.sort - baked).empty? : baked == locales.sort
      return if covered

      failures << "number-symbols.json carries #{baked.inspect}, manifest locales are #{locales.sort}"
    rescue JSON::ParserError => e
      failures << "number-symbols.json is malformed JSON: #{e.message}"
    end
  end
end

if $PROGRAM_NAME == __FILE__
  repo_data = File.expand_path("../data", __dir__)
  data_dir = ARGV[0] ? File.expand_path(ARGV[0]) : repo_data
  unless File.file?(File.join(data_dir, "manifest.json"))
    warn "verify FAILED — 1 problem(s):"
    warn "  - #{File.join(data_dir, 'manifest.json').inspect} does not exist"
    exit 1
  end
  subset = data_dir != repo_data
  failures = VerifyCldr.run(data_dir, subset: subset)
  manifest = JSON.parse(File.read(File.join(data_dir, "manifest.json")))

  if failures.empty?
    schema_files = manifest["artifacts"].keys.map { |path| SchemaCheck.schema_file_for(path) }.uniq
    warn "seal: #{manifest['artifacts'].size} artifacts verify against the manifest " \
         "(CLDR #{manifest['cldr_release']}; locales: #{manifest['locales'].join(' ')})"
    warn "schema: #{manifest['artifacts'].size} artifacts validate against " \
         "#{schema_files.size} family schemas (schemas/)"
  else
    warn "verify FAILED — #{failures.size} problem(s):"
    failures.each { |failure| warn "  - #{failure}" }
    exit 1
  end
end
