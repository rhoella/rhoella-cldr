# frozen_string_literal: true

# The collation bake (rhoella#27 build 1): UCA 16.0.0 allkeys (the DUCET
# root — CLDR 49's root tailoring is deliberately EMPTY per UTS#35) +
# the CLDR 49 tailoring deltas → compact sealed weight tables. OFFLINE
# tooling like bake_cldr.rb: CI never re-bakes; it verifies the seal.
#
#   ruby tools/bake_collation.rb
#
# After EVERY bake: ruby tools/bake_delta.rb [previous-tag] — the
# machine-readable delta vs the previous release (rhoella#33); CI
# fails when the committed delta.json is stale.
#
# Sources (pinned at the top, one constant each):
#   UCA_VERSION  the Unicode UCA release allkeys.txt comes from
#   CLDR_RELEASE the cldr-common zip the tailorings come from
# The gate: the oracle sweep against twitter_cldr 6.14 (a THROWAWAY
# bundle — the gem never re-enters the stack).

require "digest"
require "fileutils"
require "json"
require_relative "cache_dir"
require_relative "uca_root_bin"

UCA_VERSION = ENV.fetch("UCA_VERSION", "16.0.0")
CLDR_RELEASE = ENV.fetch("CLDR_RELEASE", "49.0.0")

CACHE = RhoellaCache.subdir("collation", env_var: "COLLATION_CACHE", legacy_dir: ".collation-work")
CLDR_CACHE_DIR = RhoellaCache.subdir("cldr", env_var: "CLDR_CACHE", legacy_dir: ".cldr-cache")
DATA = File.expand_path("data/collation", Dir.pwd)

# Named collation variants baked alongside the 96-locale default set
# (German phonebook DIN 5007-2: ä = ae, ö = oe, ü = ue).
EXTRA_VARIANTS = %w[de-u-co-phonebk].freeze

# ---------------------------------------------------------------------------
# 1. the root table: allkeys.txt → { "hex[ hex]*": [[p,s,t], …] }
#    Weight format in allkeys: [.P.S.T] elements, `*` marks a variable
#    primary, `|`-terminated trailing weights are part of the element.
# ---------------------------------------------------------------------------
def parse_allkeys(path)
  table = {}
  File.foreach(path) do |line|
    line = line.sub(/#.*\z/, "").strip
    next if line.empty? || line.start_with?("@")

    key_part, elements_part = line.split(";", 2)
    next unless elements_part

    key = key_part.strip.split.map { |h| h.hex.to_s(16) }.join(" ")
    next if key.empty?

    els = []
    elements_part.scan(/\[([.|*])([0-9A-Fa-f]{4})(?:\.([0-9A-Fa-f]{4}))?(?:\.([0-9A-Fa-f]{4}))?\]/) do |mark, p, s, t|
      els << { "p" => p.hex, "s" => (s || "0020").hex, "t" => (t || "0002").hex,
               "v" => mark == "*" ? 1 : 0 }
    end
    table[key] = els unless els.empty?
  end
  table
end

# ---------------------------------------------------------------------------
# 2. bake + seal
# ---------------------------------------------------------------------------
def write_sealed(name, payload)
  FileUtils.mkdir_p(DATA)
  path = File.join(DATA, name)
  # compact JSON: the weight tables are pure numbers (no human review
  # value in indentation) and the pretty form triples the package size
  File.write(path, JSON.generate(payload) << "\n")
  { "sha256" => Digest::SHA256.file(path).hexdigest, "bytes" => File.size(path) }
end

# ---------------------------------------------------------------------------
# 3. the combining classes: UCD UnicodeData.txt (field 3) → { hex: ccc }
#    for every codepoint with ccc != 0. The contraction matcher needs the
#    classes of ARBITRARY input marks, so production carries the table in
#    the sealed data instead of an engine-side UCD dependency.
# ---------------------------------------------------------------------------
UCD_URL = "https://www.unicode.org/Public/#{UCA_VERSION}/ucd/UnicodeData.txt"

def combining_classes
  path = File.join(CACHE, "UnicodeData.txt")
  unless File.exist?(path)
    raise "missing #{path} — fetch it once (curl #{UCD_URL}) and keep it in the cache; CI never downloads"
  end

  classes = {}
  File.foreach(path) do |line|
    fields = line.split(";")
    ccc = fields[3].to_i
    classes[fields[0].hex.to_s(16)] = ccc unless ccc.zero?
  end
  classes
end

# the UCD assigned ranges (Table 16's implicit rows are "Assigned code
# points" per block — assignment-boundary cps like the unassigned
# U+3400 go to the Unassigned row). Singles + First>/Last> sentinel
# pairs; surrogates and noncharacters are absent by construction.
def assigned_ranges
  path = File.join(CACHE, "UnicodeData.txt")
  ranges = []
  pending = nil
  File.foreach(path) do |line|
    fields = line.split(";")
    cp = fields[0].hex
    name = fields[1]
    if name.include?(", First>")
      pending = cp
    elsif name.include?(", Last>")
      ranges << [pending, cp] if pending
      pending = nil
    else
      if pending
        ranges << [pending, cp - 1] if cp > pending
        pending = nil
      end
      ranges << [cp, cp]
    end
  end
  ranges
end

root = parse_allkeys(File.join(CACHE, "allkeys.txt"))
raise "allkeys parsed empty" if root.empty?

ccc = combining_classes
raise "combining classes parsed empty" if ccc.empty?

assigned = assigned_ranges
raise "assigned ranges parsed empty" if assigned.empty?

root_payload = {
  "uca_version" => UCA_VERSION,
  "cldr_release" => CLDR_RELEASE,
  "weights" => root,
  "combining_classes" => ccc,
  "assigned_ranges" => assigned,
}
root_bin = UcaRootBin.build(root_payload)
FileUtils.mkdir_p(DATA)
File.binwrite(File.join(DATA, "root.bin"), root_bin)

manifest = {
  "cldr_release" => CLDR_RELEASE,
  "uca_version" => UCA_VERSION,
  "artifacts" => { "root.json" => write_sealed("root.json", root_payload) },
  "baked" => {
    "root.bin" => {
      "sha256" => Digest::SHA256.hexdigest(root_bin),
      "bytes" => root_bin.bytesize,
      "source" => "root.json",
      "format" => UcaRootBin::FORMAT,
    },
  },
}

# ---------------------------------------------------------------------------
# 4. the per-locale tailorings (rhoella#38): the CLDR 49 collation rules
#    compiled over the root table above into compact weight deltas — one
#    sealed artifact per diverging locale (data/collation/<locale>.json).
#    Locales whose default collation is root produce no artifact (root is
#    the fallback at resolution time).
# ---------------------------------------------------------------------------
require_relative "ldml_collation_compiler"

collation_dir = File.join(CACHE, "common", "collation")
raise "missing #{collation_dir} — extract the cldr-common zip into the cache" unless File.directory?(collation_dir)

# the CLDR parentLocale chain (child → parent): the inheritance the
# rules resolve through (nb → no, en-ZW → en-001) before subtag
# stripping — cldr-core's supplemental parentLocales.json
parent_locales_path = File.join(
  CLDR_CACHE_DIR, "cldr-json-#{CLDR_RELEASE}",
  "cldr-core", "supplemental", "parentLocales.json",
)
raise "missing #{parent_locales_path} — extract the cldr-json zip into the cache" unless File.file?(parent_locales_path)
parent_locales = JSON.parse(File.read(parent_locales_path))
                        .dig("supplemental", "parentLocales", "parentLocale")
                        .to_h { |child, parent| [child, parent] }

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
baked_locales = pkg_manifest["locales"]
raise "no baked locales in data/manifest.json" if baked_locales.empty?

compiler = LdmlCollationCompiler::Compiler.new(
  root_weights: root, collation_dir: collation_dir, assigned_ranges: assigned,
  parent_locales: parent_locales,
)

# Remove stale per-locale artifacts first (the locale set may have
# changed); the inventory check fails on unmanifested leftovers.
Dir.glob(File.join(DATA, "*.json")).each do |path|
  next if File.basename(path) == "root.json"

  File.delete(path)
end

tailored = 0
(baked_locales + EXTRA_VARIANTS).each do |locale|
  payload = compiler.compile(locale)
  next unless payload

  manifest["artifacts"]["#{locale}.json"] = write_sealed("#{locale}.json", payload)
  tailored += 1
end

File.write(File.join(DATA, "manifest.json"), JSON.pretty_generate(manifest) << "\n")

# seal the collation artifacts into the package manifest the engines
# verify against (merge; bake_cldr.rb owns the other entries) — the
# collation-local manifest.json seals too: the inventory check demands
# every data/**/*.json file be listed
pkg_manifest["artifacts"] = pkg_manifest["artifacts"].reject { |k, _| k.start_with?("collation/") }
pkg_manifest["artifacts"].merge!(manifest["artifacts"].transform_keys { |k| "collation/#{k}" })
pkg_manifest["artifacts"]["collation/manifest.json"] = {
  "sha256" => Digest::SHA256.file(File.join(DATA, "manifest.json")).hexdigest,
  "bytes" => File.size(File.join(DATA, "manifest.json")),
}
pkg_manifest["baked"] = (pkg_manifest["baked"] || {}).reject { |k, _| k.start_with?("collation/") }
pkg_manifest["baked"].merge!(
  manifest["baked"].to_h do |name, entry|
    ["collation/#{name}", entry.merge("source" => "collation/#{entry["source"]}")]
  end,
)
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked root: #{root.size} codepoint/sequence entries, #{ccc.size} combining classes " \
     "(UCA #{UCA_VERSION}, CLDR #{CLDR_RELEASE})"
puts "baked tailorings: #{tailored} of #{baked_locales.size} locales diverge from root " \
     "(#{manifest['artifacts'].size - 1} sealed artifacts)"
