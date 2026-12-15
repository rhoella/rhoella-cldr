# frozen_string_literal: true

# The CLDR bake pipeline for the rhoella-cldr data package: downloads
# unicode-org/cldr-json at a pinned release and bakes the compact sealed
# JSON artifacts the engine loads (data/). OFFLINE TOOLING — CI never
# re-bakes; it verifies the committed artifacts against manifest.json
# (tools/verify_cldr.rb, and every loader read in rhoella is
# checksum-verified at render time).
#
#   ruby tools/bake_cldr.rb                     # pin = CLDR_RELEASE below
#   CLDR_RELEASE=47.0.0 ruby tools/bake_cldr.rb # owner's final call
#
# The pin is ONE constant: CLDR_RELEASE (env CLDR_RELEASE overrides). The
# baked artifacts are committed: a render NEVER generates data (the
# never-generators law); re-baking happens deliberately, with the release
# bump. The .cldr-cache directory is a local fetch cache, not content.
#
# Baked artifacts (all under data/):
#   plural-rules.json        per-locale cardinal + ordinal rule strings,
#                            the exact format Rhoella::PluralRules reads
#                            (compact CLDR rule bodies, @integer/@decimal
#                            samples stripped; category order = CLDR
#                            evaluation order)
#   calendars/<locale>.json  one symbol table per baked CLDR calendar
#                            (rhoella/rhoella#169): gregorian plus the
#                            sixteen non-gregorian calendars — each with
#                            months (wide/abbreviated), days
#                            (wide/abbreviated), dayPeriods (wide),
#                            quarters (wide/abbreviated) and eras
#                            (wide/abbreviated/narrow)
#   rbnf/<locale>.json       the SpelloutRules and OrdinalRules groups
#                            verbatim (rule text cut at the first ';' —
#                            the citation variant), keyed by CLDR base
#                            value, plus "roles": which ruleset serves
#                            the spellout-cardinal / spellout-ordinal
#                            surfaces for this locale
#   list-patterns.json       per-locale listPattern types — standard/or/unit
#                            plus the -short/-narrow width variants
#                            (start/middle/end/"2" pairs)
#   number-symbols.json      per-locale number-SYMBOL set (rhoella-cldr#1):
#                            the latn symbols (decimal, group, plusSign,
#                            minusSign, percentSign), the locale's DEFAULT
#                            numbering-system id, minimumGroupingDigits and
#                            the standard decimal format pattern
#                            ("#,##0.###") — the plurimath migration's
#                            reader surface
#   manifest.json            the seal: the release pin + sha256 per
#                            artifact; the loader verifies every read
#                            against it

require "digest"
require "fileutils"
require "json"
require "net/http"

# ---------------------------------------------------------------------------
# The pins and the locale set. BAKE_LOCALES is THE checked-in constant:
# extend a group below (or add a group) and re-bake — every per-locale
# artifact widens with it. Two named groups:
#   CORE_LOCALES     the audited engine surface the package shipped from
#                    its first release (en ja zh zh-Hant fr de es ru ar
#                    ko it pt)
#   CONSUMER_LOCALES the plurimath number-symbols migration set
#                    (rhoella-cldr#1): plurimath's 27 BCP-47 table
#                    locales, plus en-US — the Fluent default locale,
#                    which CLDR carries as plain "en" (US English IS en)
# Subtag locales without their own CLDR files serve their parent's
# through the inheritance ladder (the artifact records inherited_from).
# ---------------------------------------------------------------------------
CLDR_RELEASE = ENV.fetch("CLDR_RELEASE", "49.0.0")

CORE_LOCALES = %w[en ja zh zh-Hant fr de es ru ar ko it pt].freeze

CONSUMER_LOCALES = %w[
  sr-Cyrl-ME sr-Latn-ME
  en-001 en-150 en-AU en-CA en-GB en-IE en-IN en-NZ en-SG en-US en-ZA
  pt-PT nl-BE
  it-CH fr-BE fr-CA fr-CH de-AT de-CH
  es-419 es-AR es-CO es-MX es-US
].freeze

# The FULL plurimath formatter-table surface (rhoella-cldr#1): the
# migration drops plurimath's hand-baked 96-entry table only when the
# package serves every locale it lists — these are the 58 the first
# consumer group did not carry.
PLURIMATH_LOCALES = %w[
  fil af az be bg bn bo bs ca cs cy da el eo et eu fa fi ga gl gu he hi
  hr hu hy id is ka kk km kn lo lt lv mk mr ms mt my nb nl pl ro sk sl
  sq sr sv sw ta th tr uk ur vi xh zu
].freeze

BAKE_LOCALES = (CORE_LOCALES + CONSUMER_LOCALES + PLURIMATH_LOCALES).uniq.freeze

# The cldr-json release is consumed as the immutable release asset (the
# repo's git tags lag the releases; the asset zip IS the release). The
# download URL is a single constant so the data repo can move (owner's
# call). Sources come from the local .cldr-cache extract — re-baking is
# offline after the first fetch.
CLDR_ZIP_URL = "https://github.com/unicode-org/cldr-json/releases/download/" \
               "#{CLDR_RELEASE}/cldr-#{CLDR_RELEASE}-json-full.zip"

# The ruleset that serves each surface, per locale, resolved at bake time
# and recorded in rbnf/<locale>.json "roles" so the engine follows the
# artifact instead of carrying locale policy. The ladder head is the
# locale's %spellout-numbering delegation target (CLDR marks the citation
# form that way: `0: =%spellout-cardinal-masculine=`), then the
# deterministic ladder.
CARDINAL_LADDER = %w[spellout-cardinal spellout-cardinal-masculine
                     spellout-cardinal-sinokorean spellout-cardinal-native].freeze
ORDINAL_LADDER = %w[spellout-ordinal spellout-ordinal-masculine
                    spellout-ordinal-sinokorean spellout-ordinal-native].freeze

# Calendar contexts kept (compact per the audited surface; widen by
# editing these lists and re-baking).
MONTH_CONTEXTS = { "format" => %w[wide abbreviated] }.freeze
DAY_CONTEXTS = { "format" => %w[wide abbreviated] }.freeze
DAY_PERIOD_CONTEXTS = { "format" => %w[wide] }.freeze
# The CLDR calendar symbol sources (rhoella/rhoella#169): gregorian
# lives in the dates package, the sixteen non-gregorian calendars in
# their per-calendar cldr-cal-*-full packages. Each calendar bakes into
# calendars/<locale>.json as its own top-level key with the gregorian
# table shape; a locale inherits every calendar from the same ladder
# head (verified across the baked set).
CALENDAR_SOURCES = {
  "gregorian" => %w[dates ca-gregorian.json],
  "buddhist" => %w[cal-buddhist ca-buddhist.json],
  "chinese" => %w[cal-chinese ca-chinese.json],
  "coptic" => %w[cal-coptic ca-coptic.json],
  "dangi" => %w[cal-dangi ca-dangi.json],
  "ethiopic" => %w[cal-ethiopic ca-ethiopic.json],
  "ethiopic-amete-alem" => %w[cal-ethiopic ca-ethiopic-amete-alem.json],
  "hebrew" => %w[cal-hebrew ca-hebrew.json],
  "indian" => %w[cal-indian ca-indian.json],
  "islamic" => %w[cal-islamic ca-islamic.json],
  "islamic-civil" => %w[cal-islamic ca-islamic-civil.json],
  "islamic-rgsa" => %w[cal-islamic ca-islamic-rgsa.json],
  "islamic-tbla" => %w[cal-islamic ca-islamic-tbla.json],
  "islamic-umalqura" => %w[cal-islamic ca-islamic-umalqura.json],
  "japanese" => %w[cal-japanese ca-japanese.json],
  "persian" => %w[cal-persian ca-persian.json],
  "roc" => %w[cal-roc ca-roc.json],
}.freeze
LIST_TYPES = { "listPattern-type-standard" => "standard",
               "listPattern-type-standard-short" => "standard-short",
               "listPattern-type-standard-narrow" => "standard-narrow",
               "listPattern-type-or" => "or",
               "listPattern-type-or-short" => "or-short",
               "listPattern-type-or-narrow" => "or-narrow",
               "listPattern-type-unit" => "unit",
               "listPattern-type-unit-short" => "unit-short",
               "listPattern-type-unit-narrow" => "unit-narrow" }.freeze

require_relative "cache_dir"

# ---------------------------------------------------------------------------
# Fetch + helpers. A locale id maps to its cldr-json directory with
# underscores (zh-Hant lives in zh_Hant/).
# ---------------------------------------------------------------------------
CACHE = RhoellaCache.subdir("cldr", env_var: "CLDR_CACHE", legacy_dir: ".cldr-cache")
TREE = File.join(CACHE, "cldr-json-#{CLDR_RELEASE}")

# The extracted release tree; downloads and unzips the release asset once
# (system `unzip` — the only non-Ruby tool in the pipeline).
def source(path)
  tree_ready = Dir.exist?(TREE) && !Dir.glob(File.join(TREE, "*")).empty?
  unless tree_ready
    zip_path = File.join(CACHE, "cldr-#{CLDR_RELEASE}-json-full.zip")
    unless File.exist?(zip_path)
      FileUtils.mkdir_p(CACHE)
      puts "download #{CLDR_ZIP_URL}"
      body = Net::HTTP.get(URI(CLDR_ZIP_URL))
      raise "download failed: #{CLDR_ZIP_URL}" if body.bytesize < 1_000_000

      File.binwrite(zip_path, body)
    end
    puts "extract #{zip_path}"
    system("unzip", "-oq", zip_path, "-d", TREE) || raise("unzip failed")
  end
  full = File.join(TREE, path)
  raise "missing in release: #{path}" unless File.exist?(full)

  File.read(full)
end

def cldr_dir(locale) = locale.tr("-", "_")

# The CLDR inheritance ladder for a locale id: the full id, then subtags
# stripped from the right ("en-US" → "en"; "zh-Hant-TW" → "zh-Hant" →
# "zh") — the same ladder the engine's locale resolution walks.
def locale_ladder(locale)
  parts = locale.split("-")
  parts.length.downto(1).map { |n| parts[0...n].join("-") }
end

# The first ladder entry carrying a cldr-json main/<locale>/<file>, as
# [ladder_locale, path] (JSON packages key directories with hyphens).
def inherited_json(locale, package, file)
  locale_ladder(locale).each do |candidate|
    path = "cldr-#{package}-full/main/#{candidate}/#{file}"
    return [candidate, path] if File.exist?(File.join(TREE, path))
  end
  raise "missing in release: cldr-#{package}-full/main/#{locale}/#{file} " \
        "(inheritance ladder: #{locale_ladder(locale).join(' → ')})"
end

# The first ladder entry carrying an rbnf rule-text file (the rbnf
# package keys directories with underscores), as [ladder_locale, path],
# or nil when the whole ladder lacks it (OrdinalRules is optional).
def inherited_rbnf(locale, group)
  locale_ladder(locale).each do |candidate|
    path = "cldr-rbnf/rbnf/#{cldr_dir(candidate)}-#{group}Rules.txt"
    return [candidate, path] if File.exist?(File.join(TREE, path))
  end
  nil
end

def write_json(path, data, pretty: false)
  FileUtils.mkdir_p(File.dirname(path))
  File.write(path, pretty ? JSON.pretty_generate(data) : JSON.generate(data))
end

# ---------------------------------------------------------------------------
# RBNF: the cldr-json rbnf JSON files only point at the rule text files
# (cldr-rbnf/rbnf/<locale>-SpelloutRules.txt); parse those. Rule order is
# preserved (the evaluator relies on ascending base values), each rule is
# cut at the first ';' (the citation variant — further variants and
# gender/case fragments dropped, which is citation-form semantics).
# ---------------------------------------------------------------------------
def parse_rbnf_group(text)
  sets = {}
  current = nil
  text.each_line do |line|
    if (header = /\A(%%?[A-Za-z0-9_-]+):\s*\z/.match(line))
      current = sets[header[1]] = {}
    elsif current && (rule = /\A([^:]+):\s*(.*);\s*\z/.match(line))
      # Key = the CLDR base value verbatim ("0", "-x", "x.x", "11000/1000").
      current[rule[1].strip] = rule[2]
    end
  end
  sets
end

def ruleset_exists?(groups, name, public_only: false)
  groups.any? do |group|
    group.key?("%#{name}") || (!public_only && group.key?("%%#{name}"))
  end
end

def resolve_cardinal_role(spellout)
  rule = spellout.dig("%spellout-numbering", "0")
  delegation = rule && /\A=%([A-Za-z0-9_-]+)=\z/.match(rule)&.captures&.first
  [delegation, *CARDINAL_LADDER].compact.find do |name|
    ruleset_exists?([spellout], name, public_only: true)
  end
end

# Role values are group/name paths — the engine follows the artifact with
# zero locale policy of its own. Private (%%) rulesets never serve a role.
def resolve_ordinal_role(spellout, ordinal)
  ORDINAL_LADDER.filter_map do |name|
    next "OrdinalRules/#{name}" if ruleset_exists?([ordinal], name, public_only: true)
    next "SpelloutRules/#{name}" if ruleset_exists?([spellout], name, public_only: true)
  end.first
end

def bake_rbnf(locale)
  puts "rbnf/#{locale}.json"
  spellout_dir, spellout_path = inherited_rbnf(locale, "Spellout")
  # CLDR 49 carries no RBNF for a handful of main locales (bo, eu, nb
  # and sr exist only as their no / sr-Latn data, xh, zu): the artifact
  # is omitted for them — SPELLOUT fails loudly there (the loader's
  # nil-locale law) while the number-symbols and calendar records still
  # serve (the plurimath surface needs only the symbol set).
  return nil unless spellout_path

  spellout = parse_rbnf_group(source(spellout_path))
  ordinal_path = inherited_rbnf(locale, "Ordinal")
  ordinal = ordinal_path && ordinal_path[0] == spellout_dir ? parse_rbnf_group(source(ordinal_path[1])) : {}

  cardinal_role = resolve_cardinal_role(spellout)
  ordinal_role = resolve_ordinal_role(spellout, ordinal)
  raise "no cardinal role for #{locale}" unless cardinal_role

  record = {
    "cldr_release" => CLDR_RELEASE,
    "locale" => locale,
    "roles" => {
      "cardinal" => cardinal_role && "SpelloutRules/#{cardinal_role}",
      "ordinal" => ordinal_role,
    },
    # Ruleset names keep the CLDR prefix (% public vs %% private); the
    # engine strips it for lookup, matching the ICU naming convention.
    "SpelloutRules" => spellout,
    "OrdinalRules" => ordinal,
  }
  record["inherited_from"] = spellout_dir unless spellout_dir == locale
  record
end

# ---------------------------------------------------------------------------
# Plurals: supplemental/plurals.json (cardinal) + ordinals.json (ordinal);
# compact rule bodies (samples stripped), CLDR category order preserved.
# ---------------------------------------------------------------------------
def compact_rule(rule)
  rule.split("@").first.strip
end

def bake_plurals
  puts "plural-rules.json"
  cardinal = JSON.parse(source("cldr-core/supplemental/plurals.json"))
                  .dig("supplemental", "plurals-type-cardinal")
  ordinal = JSON.parse(source("cldr-core/supplemental/ordinals.json"))
                .dig("supplemental", "plurals-type-ordinal")
  strip = lambda do |type|
    type.to_h do |locale, rules|
      [locale, rules.to_h { |key, rule| [key.delete_prefix("pluralRule-count-"), compact_rule(rule)] }]
    end
  end
  {
    "cldr_release" => CLDR_RELEASE,
    "cardinal" => strip.call(cardinal),
    "ordinal" => strip.call(ordinal),
  }
end

# ---------------------------------------------------------------------------
# Calendars: ca-gregorian.json per locale, the kept contexts only.
# ---------------------------------------------------------------------------
def keep_contexts(source, kept)
  kept.filter_map do |context, widths|
    kept_widths = source[context]&.slice(*widths)
    [context, kept_widths] if kept_widths
  end.to_h
end

def calendar_table(calendar)
  {
    "months" => keep_contexts(calendar["months"], MONTH_CONTEXTS),
    "days" => keep_contexts(calendar["days"], DAY_CONTEXTS),
    "dayPeriods" => keep_contexts(calendar["dayPeriods"], DAY_PERIOD_CONTEXTS),
    "quarters" => calendar.dig("quarters", "format")&.slice("wide", "abbreviated") || {},
    "eras" => {
      "wide" => (calendar.dig("eras", "eraNames") || {}).reject { |key, _| key.include?("-alt-variant") },
      "abbreviated" => (calendar.dig("eras", "eraAbbr") || {}).reject { |key, _| key.include?("-alt-variant") },
      "narrow" => (calendar.dig("eras", "eraNarrow") || {}).reject { |key, _| key.include?("-alt-variant") },
    },
  }
end

def bake_calendar(locale)
  puts "calendars/#{locale}.json"
  record = { "cldr_release" => CLDR_RELEASE, "locale" => locale }
  inherited = nil
  CALENDAR_SOURCES.each do |name, (package, file)|
    found, path = inherited_json(locale, package, file)
    inherited ||= found
    if found != inherited
      raise "#{name} for #{locale} inherits from #{found}, gregorian from #{inherited}"
    end

    calendar = JSON.parse(source(path)).dig("main", found, "dates", "calendars", name)
    raise "missing #{name} calendar data for #{locale}" unless calendar

    record[name] = calendar_table(calendar)
  end
  record["inherited_from"] = inherited unless inherited == locale
  record
end

# ---------------------------------------------------------------------------
# List patterns: listPatterns.json per locale, the base types only.
# ---------------------------------------------------------------------------
def bake_list_pattern(locale)
  found, path = inherited_json(locale, "misc", "listPatterns.json")
  src = JSON.parse(source(path)).dig("main", found, "listPatterns")
  baked = LIST_TYPES.filter_map do |cldr_type, type|
    pair = src[cldr_type]&.slice("start", "middle", "end", "2")
    [type, pair] if pair
  end.to_h
  raise "no listPatterns for #{locale}" if baked.empty?

  record = { "cldr_release" => CLDR_RELEASE, "locale" => locale, "types" => baked }
  record["inherited_from"] = found unless found == locale
  record
end

def bake_list_patterns
  puts "list-patterns.json"
  patterns = BAKE_LOCALES.to_h do |locale|
    [locale, bake_list_pattern(locale)]
  end
  { "cldr_release" => CLDR_RELEASE, "locales" => patterns }
end

# ---------------------------------------------------------------------------
# Number symbols (rhoella-cldr#1): per locale, the numbers.json record
# for the latn numbering system — the symbol set the Fluent NUMBER
# surface formats with (decimal, group, plusSign, minusSign,
# percentSign) — plus the locale's DEFAULT numbering-system id (CLDR
# releases move it: ar is arab in some, latn in others),
# minimumGroupingDigits (the grouping-suppression policy: primary group
# shows only from primarySize + this many integer digits) and the
# standard decimal format pattern ("#,##0.###").
# ---------------------------------------------------------------------------
def bake_number_symbols
  puts "number-symbols.json"
  symbols = BAKE_LOCALES.to_h do |locale|
    found, path = inherited_json(locale, "numbers", "numbers.json")
    numbers = JSON.parse(source(path)).dig("main", found, "numbers")
    latn = numbers["symbols-numberSystem-latn"]
    raise "no latn symbols for #{locale}" unless latn

    record = {
      "cldr_release" => CLDR_RELEASE,
      "locale" => locale,
      "default_numbering_system" => numbers["defaultNumberingSystem"],
      "symbols" => latn.slice("decimal", "group", "plusSign", "minusSign", "percentSign"),
      "minimum_grouping_digits" => numbers["minimumGroupingDigits"],
      "decimal_pattern" => numbers.dig("decimalFormats-numberSystem-latn", "standard"),
      "percent_pattern" => numbers.dig("percentFormats-numberSystem-latn", "standard"),
      "currency_pattern" => numbers.dig("currencyFormats-numberSystem-latn", "standard"),
    }
    record["inherited_from"] = found unless found == locale
    [locale, record]
  end
  { "cldr_release" => CLDR_RELEASE, "locales" => symbols }
end

# ---------------------------------------------------------------------------
# The bake: write every artifact, seal manifest.json with sha256 each.
# ---------------------------------------------------------------------------
artifacts = {}
artifacts["plural-rules.json"] = bake_plurals
BAKE_LOCALES.each { |locale| artifacts["calendars/#{locale}.json"] = bake_calendar(locale) }
BAKE_LOCALES.each do |locale|
  record = bake_rbnf(locale)
  artifacts["rbnf/#{locale}.json"] = record if record
end
artifacts["list-patterns.json"] = bake_list_patterns
artifacts["number-symbols.json"] = bake_number_symbols

data_dir = File.expand_path("../data", __dir__)
manifest = {
  "cldr_release" => CLDR_RELEASE,
  "locales" => BAKE_LOCALES,
  "artifacts" => artifacts.to_h do |path, data|
    full = File.join(data_dir, path)
    write_json(full, data)
    [path, { "sha256" => Digest::SHA256.file(full).hexdigest, "bytes" => File.size(full) }]
  end,
}
write_json(File.join(data_dir, "manifest.json"), manifest, pretty: true)
puts "baked #{artifacts.size + 1} artifacts into data/ (CLDR #{CLDR_RELEASE})"
