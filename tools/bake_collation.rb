# frozen_string_literal: true

# The collation bake (rhoella#27 build 1): UCA 16.0.0 allkeys (the DUCET
# root — CLDR 49's root tailoring is deliberately EMPTY per UTS#35) +
# the CLDR 49 tailoring deltas → compact sealed weight tables. OFFLINE
# tooling like bake_cldr.rb: CI never re-bakes; it verifies the seal.
#
#   ruby tools/bake_collation.rb
#
# Sources (pinned at the top, one constant each):
#   UCA_VERSION  the Unicode UCA release allkeys.txt comes from
#   CLDR_RELEASE the cldr-common zip the tailorings come from
# The gate: the oracle sweep against twitter_cldr 6.14 (a THROWAWAY
# bundle — the gem never re-enters the stack).

require "digest"
require "fileutils"
require "json"

UCA_VERSION = ENV.fetch("UCA_VERSION", "16.0.0")
CLDR_RELEASE = ENV.fetch("CLDR_RELEASE", "49.0.0")

CACHE = File.expand_path(".collation-work", Dir.pwd)
DATA = File.expand_path("data/collation", Dir.pwd)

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
  File.write(path, JSON.pretty_generate(payload) << "\n")
  { "sha256" => Digest::SHA256.file(path).hexdigest, "bytes" => File.size(path) }
end

root = parse_allkeys(File.join(CACHE, "allkeys.txt"))
raise "allkeys parsed empty" if root.empty?

manifest = {
  "cldr_release" => CLDR_RELEASE,
  "uca_version" => UCA_VERSION,
  "artifacts" => {
    "root.json" => write_sealed("root.json", {
      "uca_version" => UCA_VERSION,
      "cldr_release" => CLDR_RELEASE,
      "weights" => root,
    }),
  },
}
File.write(File.join(DATA, "manifest.json"), JSON.pretty_generate(manifest) << "\n")
puts "baked root: #{root.size} codepoint/sequence entries (UCA #{UCA_VERSION}, CLDR #{CLDR_RELEASE})"
