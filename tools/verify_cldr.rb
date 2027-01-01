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

  # The four Unicode break kinds of the L2/26-135 break-DFA artifact
  # (data/break-dfa.json, rhoella/rhoella-cldr#179), sorted.
  BREAK_DFA_KINDS = %w[grapheme line sentence word].freeze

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
      check_unicode_properties(data_dir, manifest, failures)
      check_segmentation_rules(data_dir, manifest, failures)
      check_transforms(data_dir, manifest, failures)
      check_unit_conversion(data_dir, manifest, failures)
      check_client_coverage(data_dir, manifest, failures)
      check_break_dfa(data_dir, manifest, failures)
      check_normalization(data_dir, manifest, failures)
      check_casing(data_dir, manifest, failures)
      check_supplementary_register(data_dir, manifest, failures)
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

    # 5. The Unicode property tables (rhoella/rhoella#442, #445): every
    #    range list is sorted, disjoint and in bounds; the enumerated
    #    properties cover U+0000..U+10FFFF exactly once (the
    #    General_Category group values C/L/LC/M/N/P/S/Z are unions that
    #    overlap their members by design and are excluded from the
    #    coverage count); every property/value alias names a real entry;
    #    the cldr_release matches the manifest's.
    GC_GROUPS = %w[C L LC M N P S Z].freeze
    MAX_CP = 0x10FFFF

    def decimal_ok?(value)
      value.is_a?(String) && /\A-?[0-9]+(?:\.[0-9]+)?\z/.match?(value)
    end

    def check_range_list(prop, value, ranges, path, failures)
      unless ranges.is_a?(Array) && !ranges.empty?
        failures << "#{path}: #{prop}.#{value} carries no ranges"
        return false
      end

      ok = true
      prev = -1
      ranges.each_with_index do |range, index|
        valid = range.is_a?(Array) && range.size == 2 && range.all? { |cp| cp.is_a?(Integer) } &&
                range[0] >= 0 && range[0] <= range[1] && range[1] <= MAX_CP
        unless valid
          failures << "#{path}: #{prop}.#{value}[#{index}] is not an in-bounds [first, last] code point range"
          ok = false
          next
        end
        if range[0] <= prev
          failures << "#{path}: #{prop}.#{value}[#{index}] is unsorted or overlaps its predecessor"
          ok = false
        end
        prev = range[1]
      end
      ok
    end

    def check_unicode_properties(data_dir, manifest, failures)
      path = "unicode-properties.json"
      return unless manifest.fetch("artifacts").key?(path)

      data = JSON.parse(File.read(File.join(data_dir, path)))
      if data["cldr_release"] != manifest["cldr_release"]
        failures << "#{path}: cldr_release #{data['cldr_release'].inspect} differs from the " \
                    "manifest's #{manifest['cldr_release'].inspect}"
      end
      properties = data["properties"]
      unless properties.is_a?(Hash) && !properties.empty?
        failures << "#{path}: carries no properties table"
        return
      end

      properties.each do |name, table|
        unless table.is_a?(Hash) && !table.empty?
          failures << "#{path}: property #{name.inspect} carries no value table"
          next
        end
        covered = []
        all_valid = true
        table.each do |value, ranges|
          unless check_range_list(name, value, ranges, path, failures)
            all_valid = false
            next
          end
          covered.concat(ranges) unless name == "General_Category" && GC_GROUPS.include?(value)
        end
        next unless all_valid

        cur = 0
        gap = nil
        covered.sort_by(&:first).each do |lo, hi|
          if lo != cur
            gap = [cur, lo]
            break
          end
          cur = hi + 1
        end
        if gap
          failures << "#{path}: #{name} does not cover U+#{gap[0].to_s(16).upcase} " \
                      "(the next range starts at U+#{gap[1].to_s(16).upcase})"
        elsif cur != MAX_CP + 1
          failures << "#{path}: #{name} coverage ends at U+#{(cur - 1).to_s(16).upcase}, not U+10FFFF"
        end
      end

      (data["property_aliases"] || {}).each do |token, prop|
        next if properties.key?(prop)

        failures << "#{path}: property alias #{token.inspect} names missing property #{prop.inspect}"
      end
      (data["value_aliases"] || {}).each do |prop, map|
        table = properties[prop]
        next unless table.is_a?(Hash) && map.is_a?(Hash)

        map.each do |token, value|
          next if table.key?(value)

          failures << "#{path}: value alias #{prop}.#{token.inspect} names missing value #{value.inspect}"
        end
      end
    rescue JSON::ParserError => e
      failures << "#{path} is malformed JSON: #{e.message}"
    end

    # 6. The segmentation rule chains (rhoella/rhoella#442): the four
    #    root rulesets each carry variables and rules, rule ids are unique
    #    within a ruleset, no rule or variable definition is empty.
    def check_segmentation_rules(data_dir, manifest, failures)
      path = "segmentation-rules.json"
      return unless manifest.fetch("artifacts").key?(path)

      data = JSON.parse(File.read(File.join(data_dir, path)))
      if data["cldr_release"] != manifest["cldr_release"]
        failures << "#{path}: cldr_release #{data['cldr_release'].inspect} differs from the " \
                    "manifest's #{manifest['cldr_release'].inspect}"
      end
      rulesets = data["rulesets"] || {}
      %w[grapheme word sentence line].each do |kind|
        section = rulesets[kind]
        unless section.is_a?(Hash) && section["variables"].is_a?(Array) && !section["variables"].empty? &&
               section["rules"].is_a?(Array) && !section["rules"].empty?
          failures << "#{path}: the root #{kind} ruleset carries no variables/rules"
          next
        end
        section["rules"].each do |rule|
          failures << "#{path}: #{kind} rule #{rule['id'].inspect} has an empty body" if rule["rule"].to_s.strip.empty?
        end
        section["rules"].map { |rule| rule["id"] }.tally.each do |id, count|
          failures << "#{path}: #{kind} rule id #{id.inspect} is declared #{count} times" if count > 1
        end
        section["variables"].each do |var|
          if var["definition"].to_s.strip.empty?
            failures << "#{path}: #{kind} variable #{var['id'].inspect} has an empty definition"
          end
        end
      end
      (data["locales"] || {}).each do |locale, kinds|
        unless kinds.is_a?(Hash) && !kinds.empty?
          failures << "#{path}: locale #{locale.inspect} carries no override section"
          next
        end
        kinds.each do |kind, section|
          next if section.is_a?(Hash) && (section["variables"].is_a?(Array) && !section["variables"].empty? ||
                                          section["rules"].is_a?(Array) && !section["rules"].empty?)

          failures << "#{path}: locale #{locale} #{kind} override carries neither variables nor rules"
        end
      end
      # The Unicode rule overrides (rhoella/rhoella-cldr#177): each names
      # an existing rule whose baked text is the recorded Unicode rule and
      # a different recorded CLDR source text.
      overrides = data["overrides"]
      if overrides && !overrides.is_a?(Array)
        failures << "#{path}: overrides is not an array"
      end
      (overrides.is_a?(Array) ? overrides : []).each do |ov|
        kind = ov["ruleset"]
        rule = kind.is_a?(String) && rulesets[kind] && rulesets[kind]["rules"].is_a?(Array) &&
               rulesets[kind]["rules"].find { |r| r["id"] == ov["rule_id"] }
        unless rule
          failures << "#{path}: override names an absent rule #{ov['rule_id'].inspect} in #{kind.inspect}"
          next
        end
        if rule["rule"] != ov["unicode_rule"]
          failures << "#{path}: #{kind} rule #{ov['rule_id']} text differs from its override's unicode_rule"
        end
        if ov["source"].to_s.strip.empty? || ov["cldr_rule"].to_s.strip.empty? ||
           ov["unicode_rule"].to_s.strip.empty?
          failures << "#{path}: #{kind} rule #{ov['rule_id']} override has an empty field"
        end
        if ov["cldr_rule"] == ov["unicode_rule"]
          failures << "#{path}: #{kind} rule #{ov['rule_id']} override does not change the CLDR rule"
        end
      end
    rescue JSON::ParserError => e
      failures << "#{path} is malformed JSON: #{e.message}"
    end

    # 7. The transforms (rhoella/rhoella#445): transform ids are unique,
    #    every forward/backward alias token resolves to its transform and
    #    direction in the alias index (and the index carries nothing
    #    else), no rule text is empty.
    def check_transforms(data_dir, manifest, failures)
      path = "transforms.json"
      return unless manifest.fetch("artifacts").key?(path)

      data = JSON.parse(File.read(File.join(data_dir, path)))
      transforms = data["transforms"]
      unless transforms.is_a?(Array) && !transforms.empty?
        failures << "#{path}: carries no transforms"
        return
      end
      transforms.map { |t| t["id"] }.tally.each do |id, count|
        failures << "#{path}: transform id #{id.inspect} is defined #{count} times" if count > 1
      end
      index = data["aliases"] || {}
      expected = 0
      transforms.each do |t|
        failures << "#{path}: transform #{t['id'].inspect} has an empty rule" if t["rule"].to_s.strip.empty?
        t["aliases"].to_a.each do |token|
          expected += 1
          next if index[token] == { "transform" => t["id"], "direction" => "forward" }

          failures << "#{path}: alias #{token.inspect} does not resolve to #{t['id']} forward"
        end
        t["backward_aliases"].to_a.each do |token|
          expected += 1
          next if index[token] == { "transform" => t["id"], "direction" => "backward" }

          failures << "#{path}: backward alias #{token.inspect} does not resolve to #{t['id']} backward"
        end
      end
      unless index.size == expected
        failures << "#{path}: the alias index carries #{index.size} tokens, the transforms declare #{expected}"
      end
    rescue JSON::ParserError => e
      failures << "#{path} is malformed JSON: #{e.message}"
    end

    # 8. The unit conversion tables (rhoella/rhoella#445): the
    #    quantities/base_units inverse pair, every unit's base unit names
    #    a quantity, regular units carry a decimal factor (and optional
    #    decimal offset), special units carry no factor/offset, prefixes
    #    carry exactly one power, constants carry decimal values.
    def check_unit_conversion(data_dir, manifest, failures)
      path = "unit-conversion.json"
      return unless manifest.fetch("artifacts").key?(path)

      data = JSON.parse(File.read(File.join(data_dir, path)))
      quantities = data["quantities"] || {}
      base_units = data["base_units"] || {}
      units = data["units"] || {}
      quantities.each do |quantity, entry|
        base = entry["base_unit"]
        unless base_units[base] == quantity
          failures << "#{path}: quantity #{quantity} base unit #{base.inspect} is not in base_units"
        end
        next unless units.key?(base)
        next if units[base]["base_unit"] == base

        failures << "#{path}: quantity #{quantity} base unit #{base} does not convert to itself"
      end
      base_units.each do |base, quantity|
        next if quantities.key?(quantity) && quantities[quantity]["base_unit"] == base

        failures << "#{path}: base_units #{base.inspect} names unknown quantity #{quantity.inspect}"
      end
      units.each do |name, entry|
        unless base_units.key?(entry["base_unit"])
          failures << "#{path}: unit #{name} converts to base unit #{entry['base_unit'].inspect}, " \
                      "which names no quantity"
        end
        if entry["special"]
          if entry["factor"] || entry["offset"]
            failures << "#{path}: unit #{name} carries both special and factor/offset"
          end
        else
          failures << "#{path}: unit #{name} carries neither factor nor special" unless entry["factor"]
          if entry["factor"] && !decimal_ok?(entry["factor"])
            failures << "#{path}: unit #{name} factor #{entry['factor'].inspect} is not a decimal string"
          end
          if entry["offset"] && !decimal_ok?(entry["offset"])
            failures << "#{path}: unit #{name} offset #{entry['offset'].inspect} is not a decimal string"
          end
        end
      end
      (data["prefixes"] || {}).each do |type, entry|
        powers = [entry["power10"], entry["power2"]].compact
        unless powers.size == 1
          failures << "#{path}: prefix #{type} carries #{powers.size} power fields, expected 1"
        end
      end
      (data["constants"] || {}).each do |name, entry|
        unless decimal_ok?(entry["value"])
          failures << "#{path}: constant #{name} value #{entry['value'].inspect} is not a decimal string"
        end
      end
    rescue JSON::ParserError => e
      failures << "#{path} is malformed JSON: #{e.message}"
    end
    # 9. The CLDR 49 client coverage data (rhoella/rhoella-cldr#176): the
    #    Tech Preview pathCoverage rules — the level vocabulary, per
    #    locale an import (null or another locale), %variables with
    #    non-empty value lists, and rules whose paths are ldml chassis
    #    with level tests (attr matchers + a level) and an elseLevel;
    #    every %variable referenced by a matcher resolves along the
    #    locale's import chain; imports name real locales and are acyclic.
    COVERAGE_LEVELS = %w[core basic moderate modern comprehensive].freeze

    def coverage_variable_chain(locales, locale)
      chain_vars = {}
      seen = {}
      cur = locale
      while cur && !seen[cur]
        seen[cur] = true
        locals = locales[cur]
        break unless locals.is_a?(Hash)

        (locals["variables"] || {}).each_key { |name| chain_vars[name] = true }
        cur = locals["import"]
      end
      chain_vars
    end

    def check_client_coverage(data_dir, manifest, failures)
      path = "client-coverage.json"
      return unless manifest.fetch("artifacts").key?(path)

      data = JSON.parse(File.read(File.join(data_dir, path)))
      if data["cldr_release"] != manifest["cldr_release"]
        failures << "#{path}: cldr_release #{data['cldr_release'].inspect} does not match the manifest " \
                    "#{manifest['cldr_release'].inspect}"
      end
      failures << "#{path}: tech_preview must be true" unless data["tech_preview"] == true
      unless data["levels"] == COVERAGE_LEVELS
        failures << "#{path}: levels #{data['levels'].inspect} are not #{COVERAGE_LEVELS.inspect}"
      end
      locales = data["locales"]
      unless locales.is_a?(Hash) && !locales.empty?
        failures << "#{path}: carries no locales"
        return
      end
      locales.each do |locale, entry|
        imp = entry["import"]
        if !imp.nil?
          if !locales.key?(imp)
            failures << "#{path}: locale #{locale} imports #{imp.inspect}, which names no locale"
          elsif imp == locale
            failures << "#{path}: locale #{locale} imports itself"
          end
        end
        variables = entry["variables"]
        if variables.is_a?(Hash)
          variables.each do |name, values|
            next if name.start_with?("%") && values.is_a?(Array) && !values.empty? &&
                    values.all? { |v| v.is_a?(String) && !v.empty? }

            failures << "#{path}: locale #{locale} variable #{name.inspect} is malformed"
          end
        else
          failures << "#{path}: locale #{locale} carries no variables map"
        end
        rules = entry["rules"]
        unless rules.is_a?(Array)
          failures << "#{path}: locale #{locale} carries no rules array"
          next
        end
        chain_vars = coverage_variable_chain(locales, locale)
        rules.each do |rule|
          lp = rule["path"]
          unless lp.is_a?(String) && lp.start_with?("//ldml/")
            failures << "#{path}: locale #{locale} rule path #{lp.inspect} is not an //ldml/ chassis"
          end
          unless COVERAGE_LEVELS.include?(rule["else"])
            failures << "#{path}: locale #{locale} rule #{lp} elseLevel #{rule['else'].inspect} is not a level"
          end
          tests = rule["tests"]
          unless tests.is_a?(Array)
            failures << "#{path}: locale #{locale} rule #{lp} carries no tests array"
            next
          end
          tests.each do |test|
            unless COVERAGE_LEVELS.include?(test["level"])
              failures << "#{path}: locale #{locale} rule #{lp} test level #{test['level'].inspect} is not a level"
            end
            (test["when"] || []).each do |matcher|
              valid = matcher["attr"].is_a?(Integer) && matcher["attr"] >= 0 &&
                      [true, false].include?(matcher["not"]) &&
                      matcher["values"].is_a?(Array) && !matcher["values"].empty?
              unless valid
                failures << "#{path}: locale #{locale} rule #{lp} carries a malformed attribute matcher"
                next
              end
              matcher["values"].each do |value|
                next unless value.start_with?("%")
                next if chain_vars[value]

                failures << "#{path}: locale #{locale} rule #{lp} references undefined variable #{value}"
              end
            end
          end
        end
      end
    rescue JSON::ParserError => e
      failures << "#{path} is malformed JSON: #{e.message}"
    end

    # 12. The UAX #14/#29 break-DFA tables (rhoella/rhoella-cldr#179):
    #     data/break-dfa.json carries the L2/26-135 PRI #555 Unicode
    #     18.0.0 DFA data for the four break kinds — each kind's symbol
    #     names unique, state names unique and consistent (every
    #     Accepting value Yes/No or a declared lookahead name, every
    #     transition's states and symbol known, no duplicate
    #     (from, symbol) pair), fallback symbols and the eot symbol
    #     resolving, and the source provenance (every file sha256
    #     recorded) present; the tailorings carry well-formed
    #     source/target mappings.
    def check_break_dfa(data_dir, manifest, failures)
      path = "break-dfa.json"
      return unless manifest.fetch("artifacts").key?(path)

      data = JSON.parse(File.read(File.join(data_dir, path)))
      if data["cldr_release"] != manifest["cldr_release"]
        failures << "#{path}: cldr_release #{data['cldr_release'].inspect} does not match the manifest " \
                    "#{manifest['cldr_release'].inspect}"
      end
      unless data["properties_artifact"] == "unicode-properties.json"
        failures << "#{path}: properties_artifact must be unicode-properties.json"
      end
      source = data["source"]
      files = source.is_a?(Hash) ? source["files"] : nil
      unless files.is_a?(Hash) && !files.empty?
        failures << "#{path}: source.files carries no provenance records"
      else
        files.each do |name, meta|
          unless meta.is_a?(Hash) && meta["sha256"].to_s.match?(/\A[0-9a-f]{64}\z/) &&
                 meta["bytes"].is_a?(Integer) && meta["bytes"].positive? &&
                 meta["date"].to_s.match?(/\A[0-9]{4}-[0-9]{2}-[0-9]{2}\z/)
            failures << "#{path}: source file #{name.inspect} carries malformed provenance"
          end
        end
      end
      kinds = data["kinds"]
      unless kinds.is_a?(Hash) && (kinds.keys.sort == BREAK_DFA_KINDS)
        failures << "#{path}: kinds #{kinds.is_a?(Hash) ? kinds.keys.inspect : kinds.inspect} are not #{BREAK_DFA_KINDS.inspect}"
        return
      end
      BREAK_DFA_KINDS.each do |kind|
        entry = kinds[kind]
        symbols = entry["symbols"].is_a?(Array) ? entry["symbols"] : []
        states = entry["states"].is_a?(Array) ? entry["states"] : []
        transitions = entry["transitions"].is_a?(Array) ? entry["transitions"] : []
        sym_names = symbols.map { |s| s["name"] }
        st_names = states.map { |s| s["name"] }
        failures << "#{path}: #{kind} duplicate symbol names" unless sym_names.uniq.size == sym_names.size
        failures << "#{path}: #{kind} duplicate state names" unless st_names.uniq.size == st_names.size

        lookaheads = states.map { |s| s["lookahead"] }.compact.uniq
        states.each do |state|
          acc = state["accepting"]
          next if %w[Yes No].include?(acc) || lookaheads.include?(acc)

          failures << "#{path}: #{kind} state #{state['name'].inspect} accepts on unknown lookahead #{acc.inspect}"
        end
        symbols.each do |sym|
          fb = sym["fallback"]
          if !fb.nil? && !sym_names.include?(fb)
            failures << "#{path}: #{kind} symbol #{sym['name'].inspect} names unknown fallback #{fb.inspect}"
          end
          unless sym["strings"].is_a?(Array)
            failures << "#{path}: #{kind} symbol #{sym['name'].inspect} carries no strings array"
          end
        end

        seen = {}
        transitions.each do |t|
          unless t.is_a?(Array) && t.size == 3
            failures << "#{path}: #{kind} malformed transition #{t.inspect[0, 60]}"
            next
          end
          from, symbol, to = t
          failures << "#{path}: #{kind} transition from unknown state #{from.inspect}" unless st_names.include?(from)
          failures << "#{path}: #{kind} transition on unknown symbol #{symbol.inspect}" unless sym_names.include?(symbol)
          failures << "#{path}: #{kind} transition to unknown state #{to.inspect}" unless st_names.include?(to)
          if seen[[from, symbol]]
            failures << "#{path}: #{kind} duplicate transition #{[from, symbol].inspect}"
          end
          seen[[from, symbol]] = true
        end

        eot_symbol = entry["eot_symbol"]
        eot = symbols.find { |s| s["name"] == eot_symbol }
        if eot.nil? || !Array(eot["strings"]).include?("eot")
          failures << "#{path}: #{kind} eot_symbol #{eot_symbol.inspect} is not a symbol carrying the string \"eot\""
        end
      end

      tailorings = data["tailorings"]
      unless tailorings.is_a?(Hash) && tailorings["line"].is_a?(Hash) && tailorings["sentence"].is_a?(Hash)
        failures << "#{path}: tailorings must carry line and sentence maps"
        return
      end
      (tailorings["line"] || {}).merge(tailorings["sentence"] || {}).each do |key, list|
        unless list.is_a?(Array) && !list.empty? &&
               list.all? { |m| m.is_a?(Hash) && m["from"].is_a?(String) && !m["from"].empty? &&
                                 m["to"].is_a?(String) && !m["to"].empty? }
          failures << "#{path}: tailoring #{key.inspect} carries a malformed mapping list"
        end
      end
    rescue JSON::ParserError => e
      failures << "#{path} is malformed JSON: #{e.message}"
    end

    # 4b. The Unicode normalization compatibility data (data/normalization.json,
    #     rhoella/rhoella#470): the NFKC/NFKD compatibility decompositions
    #     (raw one-step mappings from UCD UnicodeData.txt — exactly the code
    #     points whose full NFKD differs from their full NFD) and the
    #     Full_Composition_Exclusion list. Structural invariants: provenance,
    #     well-formed U+XXXX code points (valid scalars), sorted keys and
    #     exclusions, non-empty mappings, no self-decomposition, acyclic
    #     recursion, and the two pinned UCD 18.0.0 counts.
    def check_normalization(data_dir, manifest, failures)
      path = "normalization.json"
      return unless manifest.fetch("artifacts").key?(path)

      data = JSON.parse(File.read(File.join(data_dir, path)))
      if data["cldr_release"] != manifest["cldr_release"]
        failures << "#{path}: cldr_release #{data['cldr_release'].inspect} does not match the manifest " \
                    "#{manifest['cldr_release'].inspect}"
      end
      unless data["unicode_version"].to_s.match?(/\A[0-9]+\.[0-9]+\.[0-9]+\z/)
        failures << "#{path}: unicode_version #{data['unicode_version'].inspect} is malformed"
      end
      source = data["source"]
      files = source.is_a?(Hash) ? source["files"] : nil
      if !source.is_a?(Hash) || source["base_url"].to_s.empty?
        failures << "#{path}: source.base_url is missing"
      elsif !files.is_a?(Hash) || files.keys.sort != ["DerivedNormalizationProps.txt", "UnicodeData.txt"]
        failures << "#{path}: source.files must carry UnicodeData.txt and DerivedNormalizationProps.txt, " \
                    "got #{files.is_a?(Hash) ? files.keys.inspect : files.inspect}"
      else
        files.each do |name, meta|
          unless meta.is_a?(Hash) && meta["url"].to_s.start_with?("https://www.unicode.org/Public/") &&
                 meta["sha256"].to_s.match?(/\A[0-9a-f]{64}\z/) &&
                 meta["bytes"].is_a?(Integer) && meta["bytes"].positive?
            failures << "#{path}: source file #{name.inspect} carries malformed provenance"
          end
          if meta.is_a?(Hash) && meta.key?("date") && !meta["date"].to_s.match?(/\A[0-9]{4}-[0-9]{2}-[0-9]{2}\z/)
            failures << "#{path}: source file #{name.inspect} carries a malformed date"
          end
        end
      end

      cp_re = /\AU\+([0-9A-F]{4,6})\z/
      valid_cp = lambda do |token|
        m = cp_re.match(token.to_s)
        next false unless m

        cp = m[1].to_i(16)
        cp <= 0x10FFFF && !cp.between?(0xD800, 0xDFFF)
      end

      decompositions = data["compatibility_decompositions"]
      if !decompositions.is_a?(Hash) || decompositions.empty?
        failures << "#{path}: compatibility_decompositions must be a non-empty object"
      else
        keys = decompositions.keys
        cps = keys.map { |key| cp_re.match(key) ? Regexp.last_match(1).to_i(16) : nil }
        if cps.any?(&:nil?) || cps.any? { |cp| cp > 0x10FFFF || cp.between?(0xD800, 0xDFFF) }
          failures << "#{path}: compatibility_decompositions carries a malformed code point key"
        elsif cps != cps.sort || cps.uniq.size != cps.size
          failures << "#{path}: compatibility_decompositions keys are not sorted ascending and unique"
        end

        graph = {}
        bad = 0
        decompositions.each do |key, seq|
          unless seq.is_a?(Array) && !seq.empty? && seq.all? { |t| valid_cp.call(t) }
            failures << "#{path}: compatibility decomposition #{key} must be a non-empty array of valid code points"
            next
          end
          if seq.include?(key)
            failures << "#{path}: compatibility decomposition #{key} decomposes to itself"
          end
          graph[key] = seq if cp_re.match(key.to_s)
          bad += 1 if seq.size > 32
        end
        failures << "#{path}: #{bad} compatibility decompositions look implausible (> 32 code points)" if bad.positive?

        # Acyclic: following every target through the compatibility table
        # (canonical targets are leaves here) must reach a fixed point.
        state = {}
        cycle = nil
        visit = lambda do |node|
          return false if state[node] == :done
          return true if state[node] == :visiting

          state[node] = :visiting
          Array(graph[node]).each { |child| return true if visit.call(child) }
          state[node] = :done
          false
        end
        graph.each_key do |node|
          cycle = node if visit.call(node)
          break if cycle
        end
        failures << "#{path}: compatibility decompositions contain a cycle through #{cycle}" if cycle
      end

      exclusions = data["composition_exclusions"]
      if !exclusions.is_a?(Array) || exclusions.empty?
        failures << "#{path}: composition_exclusions must be a non-empty array"
      elsif exclusions.any? { |t| !valid_cp.call(t) }
        failures << "#{path}: composition_exclusions carries a malformed code point"
      else
        cps = exclusions.map { |t| cp_re.match(t)[1].to_i(16) }
        if cps != cps.sort || cps.uniq.size != cps.size
          failures << "#{path}: composition_exclusions is not sorted ascending and unique"
        end
      end
    rescue JSON::ParserError => e
      failures << "#{path} is malformed JSON: #{e.message}"
    end

    # 4c. The Unicode casing data (data/casing.json, rhoella/rhoella-cldr#190):
    #     the simple mappings (UnicodeData.txt fields 12-14), the
    #     SpecialCasing.txt entries (unconditional + conditional/language)
    #     and the CaseFolding.txt full/Turkic folding maps. Structural
    #     invariants: provenance (three pinned UCD 18.0.0 sources), U+XXXX
    #     shape (valid scalars), sorted simple keys, sorted special entries,
    #     and the pinned counts.
    def check_casing(data_dir, manifest, failures)
      path = "casing.json"
      return unless manifest.fetch("artifacts").key?(path)

      data = JSON.parse(File.read(File.join(data_dir, path)))
      if data["cldr_release"] != manifest["cldr_release"]
        failures << "#{path}: cldr_release #{data['cldr_release'].inspect} does not match the manifest"
      end
      unless data["unicode_version"].to_s.match?(/\A[0-9]+\.[0-9]+\.[0-9]+\z/)
        failures << "#{path}: unicode_version #{data['unicode_version'].inspect} is malformed"
      end
      files = data.dig("source", "files")
      expected_sources = %w[CaseFolding.txt SpecialCasing.txt UnicodeData.txt]
      unless files.is_a?(Hash) && files.keys.sort == expected_sources
        failures << "#{path}: source.files must carry #{expected_sources.join(', ')}, " \
                    "got #{files.is_a?(Hash) ? files.keys.inspect : files.inspect}"
      else
        files.each do |name, meta|
          unless meta.is_a?(Hash) && meta["url"].to_s.start_with?("https://www.unicode.org/Public/") &&
                 meta["sha256"].to_s.match?(/\A[0-9a-f]{64}\z/) &&
                 meta["bytes"].is_a?(Integer) && meta["bytes"].positive?
            failures << "#{path}: source file #{name.inspect} carries malformed provenance"
          end
        end
      end

      cp_re = /\AU\+([0-9A-F]{4,6})\z/
      valid_cp = lambda do |token|
        m = cp_re.match(token.to_s)
        next false unless m

        cp = m[1].to_i(16)
        cp <= 0x10FFFF && !cp.between?(0xD800, 0xDFFF)
      end

      simple = data["simple"]
      if !simple.is_a?(Hash) || simple.keys.sort != %w[lower title upper]
        failures << "#{path}: simple must carry the upper, lower and title maps"
      else
        %w[upper lower title].each do |kind|
          map = simple[kind]
          unless map.is_a?(Hash) && !map.empty? && map.all? { |k, v| valid_cp.call(k) && valid_cp.call(v) }
            failures << "#{path}: simple.#{kind} must be a non-empty U+XXXX map"
          end
        end
      end

      special = data["special"]
      if !special.is_a?(Array) || special.empty?
        failures << "#{path}: special must be a non-empty array"
      else
        special.each_with_index do |entry, idx|
          ok = entry.is_a?(Hash) &&
               %w[code lower title upper].all? { |k| entry.key?(k) } &&
               valid_cp.call(entry["code"]) &&
               %w[lower title upper].all? { |k| entry[k].is_a?(Array) && entry[k].all? { |t| valid_cp.call(t) } } &&
               (entry["language"].nil? || %w[az lt tr].include?(entry["language"])) &&
               (entry["condition"].nil? || %w[After_I After_Soft_Dotted Before_Dot Final_Sigma More_Above
                                               Not_Before_Dot].include?(entry["condition"]))
          failures << "#{path}: special[#{idx}] is malformed" unless ok
        end
      end

      folding = data["folding"]
      if !folding.is_a?(Hash) || folding.keys.sort != %w[default turkic]
        failures << "#{path}: folding must carry the default and turkic maps"
      else
        %w[default turkic].each do |kind|
          map = folding[kind]
          ok = map.is_a?(Hash) && !map.empty? &&
               map.all? { |k, v| valid_cp.call(k) && v.is_a?(Array) && !v.empty? && v.all? { |t| valid_cp.call(t) } }
          failures << "#{path}: folding.#{kind} must be a non-empty U+XXXX map" unless ok
        end
      end
    rescue JSON::ParserError => e
      failures << "#{path} is malformed JSON: #{e.message}"
    end

    # 4d. The CLDR supplementary register (data/script-metadata.json,
    #     territory-info.json, primary-zones.json, calendar-data.json,
    #     code-mappings.json, language-groups.json; rhoella/rhoella-cldr#191):
    #     the top-level shape of each register artifact (cldr_release + the
    #     payload object) and the pinned record counts.
    REGISTER_COUNTS = {
      "script-metadata.json" => ["scripts", 184],
      "territory-info.json" => ["territories", 258],
      "primary-zones.json" => ["zones", 11],
      "calendar-data.json" => ["calendars", 18],
      "code-mappings.json" => ["mappings", 492],
      "language-groups.json" => ["groups", 116],
    }.freeze

    def check_supplementary_register(data_dir, manifest, failures)
      REGISTER_COUNTS.each do |path, (key, count)|
        next unless manifest.fetch("artifacts").key?(path)

        data = JSON.parse(File.read(File.join(data_dir, path)))
        if data["cldr_release"] != manifest["cldr_release"]
          failures << "#{path}: cldr_release #{data['cldr_release'].inspect} does not match the manifest"
        end
        payload = data[key]
        if !payload.is_a?(Hash) || payload.size != count
          failures << "#{path}: #{key} must be an object of #{count} records, " \
                      "got #{payload.is_a?(Hash) ? payload.size : payload.class}"
        end
      end
      if manifest.fetch("artifacts").key?("language-groups.json")
        data = JSON.parse(File.read(File.join(data_dir, "language-groups.json")))
        members = data["by_language"]
        if !members.is_a?(Hash) || members.size != 6278
          failures << "language-groups.json: by_language must carry 6278 member codes"
        end
      end
    rescue JSON::ParserError => e
      failures << "supplementary register is malformed JSON: #{e.message}"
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
