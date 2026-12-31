# frozen_string_literal: true

# The client-coverage bake (rhoella/rhoella-cldr#176): the CLDR 49
# path-coverage data — cldr-core/pathCoverage/*.txt, "Tech Preview data
# files that can be used to find the coverage levels for each path in
# each locale file" (the per-path CLDR coverage levels: core, basic,
# moderate, modern, comprehensive) — sealed into the global
# data/client-coverage.json. OFFLINE tooling like bake_cldr.rb: CI
# never re-bakes; it verifies the seal.
#
#   ruby tools/bake_client_coverage.rb
#
# The Tech Preview text format (cldr-core/pathCoverage/README.md) is
# preserved structurally: per locale file
#   * import      — the imported locale ("root" for every file but root),
#   * variables   — the %name = value,value,… assignments (raw value
#                   lists; matcher values reference them as "%name"),
#   * rules       — one entry per `path=<chassis>` rule: its level tests
#                   in file order (each test = the attrN matchers since
#                   the previous level line, ANDed, plus the level) and
#                   the rule's elseLevel.
# The client resolves a query by merging the import chain (a file's
# rules/variables override the imported ones), then matching the
# chassis and its attribute values against the tests in order.
#
# After EVERY bake: ruby tools/bake_delta.rb [previous-tag] — the
# machine-readable delta vs the previous release; CI fails when the
# committed delta.json is stale.

require "digest"
require "json"
require_relative "cache_dir"

CLDR_RELEASE = ENV.fetch("CLDR_RELEASE", "49.1.0")
CLDR_CACHE_DIR = RhoellaCache.subdir("cldr", env_var: "CLDR_CACHE", legacy_dir: ".cldr-cache")
SOURCE_DIR = File.join(CLDR_CACHE_DIR, "cldr-json-#{CLDR_RELEASE}", "cldr-core", "pathCoverage")
DATA_PATH = File.expand_path("data/client-coverage.json", Dir.pwd)

LEVELS = %w[core basic moderate modern comprehensive].freeze

raise "missing #{SOURCE_DIR} — extract the cldr-json zip into the cache" unless File.directory?(SOURCE_DIR)

# Parse one pathCoverage file (the README grammar: import | variable
# assignment | rule, ignoring blank lines and '#' comments).
def parse_file(name, text)
  import = nil
  variables = {}
  rules = []
  current = nil
  matchers = []
  text.each_line do |raw|
    line = raw.strip
    next if line.empty? || line.start_with?("#")

    if line.start_with?("import=")
      raise "#{name}: import must precede variables and rules" if import || !variables.empty? || !rules.empty? || current

      import = line.delete_prefix("import=")
      raise "#{name}: empty import" if import.empty?
    elsif line.start_with?("%")
      raise "#{name}: variable assignment after rules" if !rules.empty? || current

      var, values = line.split("=", 2)
      raise "#{name}: malformed variable assignment #{line.inspect}" if var.nil? || var.length < 2 || values.nil? || values.empty?
      raise "#{name}: duplicate variable #{var}" if variables.key?(var)

      variables[var] = values.split(",", -1).tap do |list|
        raise "#{name}: empty value in #{var}" if list.any?(&:empty?)
      end
    elsif line.start_with?("path=")
      raise "#{name}: unterminated rule before #{line[0, 40].inspect}" if current

      current = { "path" => line.delete_prefix("path="), "tests" => [], "else" => nil }
      rules << current
      matchers = []
    elsif line.start_with?("attr")
      m = /\Aattr(\d+)=(.*)\z/.match(line)
      raise "#{name}: malformed attribute matcher #{line.inspect}" unless m
      raise "#{name}: attribute matcher outside a rule" unless current

      raw_values = m[2]
      negated = raw_values.start_with?("!")
      values = (negated ? raw_values[1..] : raw_values).split(",", -1)
      raise "#{name}: empty attribute matcher #{line.inspect}" if values.empty? || values.any?(&:empty?)

      matchers << { "attr" => m[1].to_i, "not" => negated, "values" => values }
    elsif line.start_with?("level=") || line.start_with?("elseLevel=")
      raise "#{name}: #{line.split('=').first} outside a rule" unless current

      if line.start_with?("level=")
        level = line.delete_prefix("level=")
        raise "#{name}: unknown level #{level.inspect}" unless LEVELS.include?(level)

        current["tests"] << { "when" => matchers, "level" => level }
        matchers = []
      else
        raise "#{name}: two elseLevel lines in one rule" if current["else"]

        level = line.delete_prefix("elseLevel=")
        raise "#{name}: unknown elseLevel #{level.inspect}" unless LEVELS.include?(level)

        current["else"] = level
        matchers = []
        current = nil
      end
    else
      raise "#{name}: unrecognized line #{line.inspect}"
    end
  end
  raise "#{name}: unterminated rule (missing elseLevel)" if current
  raise "#{name}: rule without elseLevel" if rules.any? { |rule| rule["else"].nil? }

  { "import" => import, "variables" => variables, "rules" => rules }
end

# Every "%name" matcher value must resolve to a variable in the
# locale's own file or one of its imports (a variable's values are
# plain ids, never other variables).
def check_references(locales, failures)
  locales.each do |locale, entry|
    chain = []
    seen = {}
    cur = locale
    while cur
      raise "import cycle at #{locale} (#{cur})" if seen[cur]

      seen[cur] = true
      chain << cur
      cur = locales.dig(cur, "import")
      raise "#{locale}: import #{cur.inspect} names no locale" if cur && !locales.key?(cur)
    end
    defined = chain.flat_map { |name| locales[name]["variables"].keys }.to_h { |v| [v, true] }
    entry["rules"].each do |rule|
      rule["tests"].each do |test|
        test["when"].each do |matcher|
          matcher["values"].each do |value|
            next unless value.start_with?("%")
            failures << "#{locale}: rule #{rule['path']} references undefined variable #{value}" unless defined[value]
          end
        end
      end
    end
  end
end

files = Dir.glob(File.join(SOURCE_DIR, "*.txt")).sort
raise "no pathCoverage files in #{SOURCE_DIR}" if files.empty?

locales = {}
files.each do |path|
  name = File.basename(path, ".txt")
  locales[name] = parse_file(name, File.read(path))
end
locales = locales.sort.to_h

failures = []
check_references(locales, failures)
raise "client coverage invariant failures:\n  - #{failures.join("\n  - ")}" unless failures.empty?

payload = {
  "cldr_release" => CLDR_RELEASE,
  "tech_preview" => true,
  "levels" => LEVELS,
  "locales" => locales,
}
File.write(DATA_PATH, JSON.generate(payload) << "\n")

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
pkg_manifest["artifacts"]["client-coverage.json"] = {
  "sha256" => Digest::SHA256.file(DATA_PATH).hexdigest,
  "bytes" => File.size(DATA_PATH),
}
pkg_manifest["artifacts"] = pkg_manifest["artifacts"].sort.to_h
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

rules = locales.values.sum { |entry| entry["rules"].size }
tests = locales.values.sum { |entry| entry["rules"].sum { |rule| rule["tests"].size } }
variables = locales.values.sum { |entry| entry["variables"].size }
puts "baked client coverage: #{locales.size} locales, #{rules} rules, #{tests} tests, " \
     "#{variables} variables (CLDR #{CLDR_RELEASE}, Tech Preview)"
