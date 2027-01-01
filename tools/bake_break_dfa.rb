# frozen_string_literal: true

# The UAX #14/#29 break-DFA bake (rhoella/rhoella-cldr#179, 2027 backlog
# P1-9): the Unicode deterministic-finite-automaton tables for grapheme
# cluster, word, sentence and line breaking — L2/26-135 "Finite automata
# for line breaking and segmentation" (Bastian & Leroy, 2026-07-27,
# https://www.unicode.org/L2/L2026/26135-finite-automata.pdf), the PRI
# #555 review data files for Unicode 18.0.0 — sealed into the global
# data/break-dfa.json.
#
# The files are not (yet) in the UCD tree: PRI #555
# (https://www.unicode.org/review/pri555/) closed 2026-10-05 with the
# resolution "Feedback received has been incorporated into the text, and
# the UTS will be published"; the proposal says files for later versions
# "would likely be published at https://unicode.org/Public/<version>/
# ucd/auxiliary/". Until that publication lands the pinned 18.0.0 files
# stay on the review directory, and this artifact records the exact URL
# and the sha256 of every source file it parsed. When Unicode publishes
# the tables in the UCD tree, re-bake against those files: a hash
# mismatch raises (update SOURCES with the canonical files and the new
# sha256s after diffing the content).
#
# Each kind (grapheme, word, sentence, line) carries three files:
#
#   <Kind>Symbols.txt      symbol name ; UnicodeSet definition ; optional
#                          non-dictionary fallback symbol (dictionary
#                          symbols of the complex-context scripts; a
#                          null fallback is a regular symbol)
#   <Kind>States.txt       state name ; Accepting (Yes | No | lookahead
#                          name) ; lookahead name or empty ; break type
#                          (line: "" | Mandatory; word: "" | Letter |
#                          Number; sentence: "" | Nonterminated;
#                          grapheme: none)
#   <Kind>Transitions.txt  from state ; symbol ; to state
#
# plus the tailoring files (character mappings: UnicodeSet source ;
# single-element UnicodeSet target — CSS line-break normal/loose, the
# ja/zh line-break and the Greek sentence tailoring). The set
# expressions are verbatim: symbols keep their UnicodeSet text (the
# engine resolves it against the sibling artifact
# data/unicode-properties.json — properties_artifact); string elements
# ([{eot}], the shadow symbols [{NAME}]) are recorded per symbol as
# `strings`. The symbol carrying the end-of-text marker "eot" is named
# per kind (`eot_symbol`). The transition lookup algorithm is the
# L2/26-135 §9.3.2 pseudocode (break-to-break language, lookahead
# positions).
#
# Sources are read from the offline cache:
#
#   <CLDR_CACHE>/break-dfa-18.0.0/   (override the directory with
#                                     BREAK_DFA_CACHE)
#
# Fetch the files once (each sha256-pinned below):
#
#   mkdir -p "$CLDR_CACHE/break-dfa-18.0.0" && cd "$CLDR_CACHE/break-dfa-18.0.0"
#   for f in GraphemeClusterBreak{,Symbols,States,Transitions}.txt ...; do
#     curl -sL -o "$f" "https://unicode.org/review/pri555/18.0.0/$f"; done
#
# OFFLINE tooling like bake_cldr.rb: CI never re-bakes; it verifies the
# seal.
#
#   ruby tools/bake_break_dfa.rb
#
# After EVERY bake: ruby tools/bake_delta.rb [previous-tag] — the
# machine-readable delta vs the previous release; CI fails when the
# committed delta.json is stale.

require "digest"
require "json"
require_relative "cache_dir"

UNICODE_VERSION = ENV.fetch("BREAK_DFA_VERSION", "18.0.0")
CLDR_RELEASE = ENV.fetch("CLDR_RELEASE", "49.1.0")
CLDR_CACHE_DIR = RhoellaCache.subdir("cldr", env_var: "CLDR_CACHE", legacy_dir: ".cldr-cache")
DFA_DIR = if ENV["BREAK_DFA_CACHE"].to_s.empty?
            File.join(CLDR_CACHE_DIR, "break-dfa-#{UNICODE_VERSION}")
          else
            File.expand_path(ENV["BREAK_DFA_CACHE"])
          end
BASE_URL = "https://unicode.org/review/pri555/#{UNICODE_VERSION}"
DOCUMENT_URL = "https://www.unicode.org/L2/L2026/26135-finite-automata.pdf"
PRI_URL = "https://unicode.org/review/pri555/"

# The four break kinds → source file prefix.
KINDS = {
  "grapheme" => "GraphemeClusterBreak",
  "word" => "WordBreak",
  "sentence" => "SentenceBreak",
  "line" => "LineBreak",
}.freeze

# Tailoring files → kind → key (the file-name suffix after the prefix).
TAILORINGS = {
  "line" => %w[cj loose loose_cj normal normal_cj].to_h { |k| [k, "LineBreakTailoring_#{k}.txt"] },
  "sentence" => { "el" => "SentenceBreakTailoring_el.txt" },
}.freeze

# file name => pinned sha256 of the 18.0.0 PRI #555 bytes.
SOURCES = {
  "GraphemeClusterBreakSymbols.txt" => "c868d341d93d3ea4cf42611a3e239970ef25f85f69a12ba3cccd870725f11774",
  "GraphemeClusterBreakStates.txt" => "f168f558ec99ad08406023254db3191c7ff5847828704fcfc9ccd38308668bfe",
  "GraphemeClusterBreakTransitions.txt" => "64e20fbeb34c9d84e53d6a0f4d46cb74391a56907ae5d57e770e22031a06ff92",
  "WordBreakSymbols.txt" => "d8f8a6d3e50f05cad56662019c0e0a44b00230a0ceed0df171fc3ff84252c398",
  "WordBreakStates.txt" => "b31e084103cda4fb7ba8e1f3b6d4d3e7026118866bb431fbc8385ff5340a81ac",
  "WordBreakTransitions.txt" => "7bf1f982a20c3bd7bcd138b32ac2fc7ee2b7cbcb98f4c45532db355397fcb96b",
  "SentenceBreakSymbols.txt" => "69c0f7873988f18bff097b962781def90252f2c36e000980793734a36584ccaf",
  "SentenceBreakStates.txt" => "c56479043a975ab06327d238377e190ba727b32b765e8971db84336a5f4e44f3",
  "SentenceBreakTransitions.txt" => "850ae4cbb32d13d9b33246883095072e603522a75304a76ed1050cb72428fbfe",
  "LineBreakSymbols.txt" => "ef82472f0bc0c6d09836d25cbcef88972ba132f90c52138892f32f44b579cf51",
  "LineBreakStates.txt" => "05837efcd4a5955097f0a8c3d65be47f181af9937c298b53c3c26476f1487489",
  "LineBreakTransitions.txt" => "b39254e52109a566211b021c4a8a5ba799094ae72cfcffd101eab4ef0a7eb523",
  "LineBreakTailoring_cj.txt" => "09cc12f722693e31a3b9d8e69985ea85a7a3522c2669c45ba64f6f7ed9b3f0d4",
  "LineBreakTailoring_loose.txt" => "4c371b16f36b0f32e4304703b2e2bedeb7fa7fba7ddddecded041e58ca97f65e",
  "LineBreakTailoring_loose_cj.txt" => "135c3f6c375e2e73fa8c7053d8233ff4d94811066b547840e2bbebb422580947",
  "LineBreakTailoring_normal.txt" => "7dc082e0979f96b7a6b38ccda8eb1e4bce87a49b98ffdbe11411df8f2b322574",
  "LineBreakTailoring_normal_cj.txt" => "0f531becf76c1c3c30f88c6bea940d94468e0eeb76a97d830a184a8168d7595b",
  "SentenceBreakTailoring_el.txt" => "9fee16b291912fe46121f9edcc1a064870b01888957bbb86f6f51220bae1fd83",
}.freeze

# Read and verify one source file: the pinned sha256, the version in
# the title line, and the `# Date:` header (provenance).
def read_source(name)
  path = File.join(DFA_DIR, name)
  unless File.file?(path)
    raise "missing break-DFA source #{name.inspect} — fetch #{BASE_URL}/#{name} into #{DFA_DIR} " \
          "(see the header of tools/bake_break_dfa.rb; CI never downloads)"
  end

  bytes = File.binread(path)
  actual = Digest::SHA256.hexdigest(bytes)
  expected = SOURCES.fetch(name)
  if actual != expected
    raise "#{name}: sha256 #{actual} does not match the pinned #{expected} — the source changed; " \
          "diff it against the pinned PRI #555 18.0.0 file before updating SOURCES"
  end

  text = bytes.force_encoding("UTF-8")
  title = text[/\A#\s+(\S+)/, 1].to_s
  unless title.include?("-#{UNICODE_VERSION}")
    raise "#{name}: title #{title.inspect} does not name the expected version #{UNICODE_VERSION}"
  end

  date = text[/^#\s*Date:\s*(\d{4}-\d{2}-\d{2})/o, 1]
  raise "#{name}: no `# Date:` header" unless date

  [text, { "sha256" => actual, "bytes" => bytes.bytesize, "date" => date }]
end

def data_lines(text)
  text.each_line.map(&:chomp).reject { |line| line.strip.empty? || line.start_with?("#") }
end

def split_fields(line, name, lineno, allowed)
  fields = line.split(";", -1).map(&:strip)
  unless allowed.include?(fields.size)
    raise "#{name}: line #{lineno}: expected #{allowed.join('/')} fields, got #{fields.size}: #{line.inspect}"
  end

  fields
end

# Parse a Symbols file: name ; UnicodeSet ; [fallback symbol].
def parse_symbols(text, name)
  out = []
  text.each_line.with_index(1) do |line, lineno|
    next if line.strip.empty? || line.start_with?("#")

    fields = split_fields(line.chomp, name, lineno, [2, 3])
    set = fields[1]
    strings = set.scan(/\[\{([^{}]+)\}\]/).flatten
    out << {
      "name" => fields[0],
      "set" => set,
      "fallback" => fields[2].to_s.empty? ? nil : fields[2],
      "strings" => strings,
    }
  end
  out
end

# Parse a States file: name ; Accepting ; lookahead ; break type.
def parse_states(text, name)
  out = []
  text.each_line.with_index(1) do |line, lineno|
    next if line.strip.empty? || line.start_with?("#")

    fields = split_fields(line.chomp, name, lineno, [4])
    out << {
      "name" => fields[0],
      "accepting" => fields[1],
      "lookahead" => fields[2].empty? ? nil : fields[2],
      "break_type" => fields[3].empty? ? nil : fields[3],
    }
  end
  out
end

# Parse a Transitions file: from state ; symbol ; to state.
def parse_transitions(text, name)
  out = []
  text.each_line.with_index(1) do |line, lineno|
    next if line.strip.empty? || line.start_with?("#")

    fields = split_fields(line.chomp, name, lineno, [3])
    out << fields
  end
  out
end

# Parse a tailoring file: source UnicodeSet ; target UnicodeSet.
def parse_tailoring(text, name)
  out = []
  text.each_line.with_index(1) do |line, lineno|
    next if line.strip.empty? || line.start_with?("#")

    fields = split_fields(line.chomp, name, lineno, [2])
    out << { "from" => fields[0], "to" => fields[1] }
  end
  out
end

files = {}
kinds = {}
KINDS.each do |kind, prefix|
  sym_name = "#{prefix}Symbols.txt"
  st_name = "#{prefix}States.txt"
  tr_name = "#{prefix}Transitions.txt"

  sym_text, sym_meta = read_source(sym_name)
  st_text, st_meta = read_source(st_name)
  tr_text, tr_meta = read_source(tr_name)
  files[sym_name] = sym_meta
  files[st_name] = st_meta
  files[tr_name] = tr_meta

  symbols = parse_symbols(sym_text, sym_name)
  states = parse_states(st_text, st_name)
  transitions = parse_transitions(tr_text, tr_name)

  sym_names = symbols.map { |s| s["name"] }
  st_names = states.map { |s| s["name"] }
  raise "#{sym_name}: duplicate symbol names" unless sym_names.uniq.size == sym_names.size
  raise "#{st_name}: duplicate state names" unless st_names.uniq.size == st_names.size

  lookaheads = states.map { |s| s["lookahead"] }.compact.uniq
  states.each do |state|
    acc = state["accepting"]
    next if %w[Yes No].include?(acc)
    unless lookaheads.include?(acc)
      raise "#{st_name}: state #{state['name'].inspect} accepts on unknown lookahead #{acc.inspect}"
    end
  end

  symbols.each do |sym|
    fb = sym["fallback"]
    next if fb.nil?
    raise "#{sym_name}: symbol #{sym['name'].inspect} names unknown fallback #{fb.inspect}" unless sym_names.include?(fb)
  end

  seen = {}
  transitions.each do |from, symbol, to|
    raise "#{tr_name}: transition from unknown state #{from.inspect}" unless st_names.include?(from)
    raise "#{tr_name}: transition on unknown symbol #{symbol.inspect}" unless sym_names.include?(symbol)
    raise "#{tr_name}: transition to unknown state #{to.inspect}" unless st_names.include?(to)

    key = [from, symbol]
    raise "#{tr_name}: duplicate transition #{key.inspect}" if seen[key]

    seen[key] = true
  end

  eot_symbols = symbols.select { |s| s["strings"].include?("eot") }.map { |s| s["name"] }
  raise "#{sym_name}: expected exactly one symbol carrying the eot string, found #{eot_symbols.inspect}" unless eot_symbols.size == 1

  kinds[kind] = {
    "symbols" => symbols,
    "states" => states,
    "transitions" => transitions,
    "eot_symbol" => eot_symbols.first,
  }
end

tailorings = {}
TAILORINGS.each do |kind, map|
  tailorings[kind] = {}
  map.sort.each do |key, name|
    text, meta = read_source(name)
    files[name] = meta
    tailorings[kind][key] = parse_tailoring(text, name)
  end
end

payload = {
  "cldr_release" => CLDR_RELEASE,
  "unicode_version" => UNICODE_VERSION,
  "properties_artifact" => "unicode-properties.json",
  "source" => {
    "document" => "L2/26-135, Finite automata for line breaking and segmentation (Bastian & Leroy, 2026-07-27)",
    "document_url" => DOCUMENT_URL,
    "pri" => PRI_URL,
    "base_url" => BASE_URL,
    "status" => "PRI #555 closed 2026-10-05 (feedback incorporated; publication pending — expected under " \
                "https://www.unicode.org/Public/#{UNICODE_VERSION}/ucd/auxiliary/)",
    "files" => files.sort.to_h,
  },
  "kinds" => kinds,
  "tailorings" => tailorings,
}

path = File.expand_path("data/break-dfa.json", Dir.pwd)
File.write(path, JSON.generate(payload) << "\n")

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
pkg_manifest["artifacts"]["break-dfa.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

summary = KINDS.keys.map do |kind|
  k = kinds[kind]
  "#{kind} #{k['symbols'].size}s/#{k['states'].size}st/#{k['transitions'].size}t"
end.join(", ")
tail_counts = tailorings.map { |kind, map| "#{kind} #{map.sum { |_k, v| v.size }}" }.join(", ")
puts "baked break DFA #{UNICODE_VERSION}: #{summary}; tailorings #{tail_counts}; " \
     "#{files.size} source files; #{File.size(path)} bytes"
