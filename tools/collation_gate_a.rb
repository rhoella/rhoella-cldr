# frozen_string_literal: true

# GATE A v2 (rhoella#27 build 1): comparator validation against the
# oracle's own data AND its own element pipeline. The oracle
# (twitter_cldr 6.14, throwaway bundle) exposes
# code_point_collation_elements — we compare MY elements vs ITS
# elements per corpus string: same table (FractionalUCA_SHORT), same
# implicit generator — any divergence is my algorithm, not version
# skew.
#
#   BUNDLE_GEMFILE=oracle.Gemfile bundle exec ruby tools/collation_gate_a.rb

require "twitter_cldr"
require "json"

GEM_ROOT = File.join(Gem.default_dir, "gems/twitter_cldr-6.14.0")
FRACTIONAL = File.join(GEM_ROOT, "resources/collation/FractionalUCA_SHORT.txt")

# -- parse: each bracket = one element [p-bytes, s-bytes, t-bytes];
#    byte lists become big-endian ints ([] = level weight 0) ----------
def parse_fractional(path)
  table = {}
  File.foreach(path) do |line|
    line = line.sub(/#.*\z/, "").strip
    next if line.empty? || line.start_with?("[")

    key_part, elems = line.split(";", 2)
    next unless elems

    key = key_part.strip.split.map { |h| h.hex.to_s(16) }.join(" ")
    next if key.empty?

    els = elems.scan(/\[([^\]]*)\]/).map do |(group)|
      parts = group.split(",").map(&:strip)
      parts.map { |b| b.empty? ? 0 : b.split.map { |x| x.to_i(16) }.reduce(0) { |a, w| (a << 8) | w } }
    end
    table[key] = els unless els.all? { |el| el == [0, 0, 0] }
  end
  table
end

# -- my comparator: greedy longest contraction + table/implicit --------
class ElementComparator
  def initialize(table, implicit)
    @table = table
    @implicit = implicit
    @sequences = table.keys.select { |k| k.include?(" ") }
                       .sort_by { |k| -k.count(" ") }
  end

  def elements(str)
    els = []
    cps = str.each_codepoint.to_a
    i = 0
    while i < cps.length
      candidates = @sequences.select do |k|
        seq = k.split(" ").map { |h| h.hex }
        seq.length <= cps.length - i && cps[i, seq.length] == seq
      end.sort_by { |k| -k.count(" ") }
      matched = false
      candidates.each do |k|
        seq = k.split(" ").map { |h| h.hex }
        next unless cps[i, seq.length] == seq

        els.concat(@table[k])
        i += seq.length
        matched = true
        break
      end
      next if matched

      cp = cps[i]
      els.concat(@table[cp.to_s(16)] || @implicit.call(cp))
      i += 1
    end
    els
  end
end

implicit = ->(cp) {
  TwitterCldr::Collation::ImplicitCollationElements.for_code_point(cp)
}

table = parse_fractional(FRACTIONAL)
raise "fractional table empty" if table.empty?

comparator = ElementComparator.new(table, implicit)
oracle_collator = TwitterCldr::Collation::Collator.new(:en)

work = File.expand_path("../.collation-work", __dir__)
corpus = JSON.parse(File.read(File.join(work, "oracle-en.json")))
gates = 0
failures = []

corpus.each do |s|
  # code_point_collation_elements consumes the codepoints it weighs and
  # returns ONE group per call — loop to drain the string
  cps = s.codepoints
  want = []
  until cps.empty?
    want.concat(oracle_collator.send(:code_point_collation_elements, cps))
  end
  mine = comparator.elements(s)
  if mine == want
    gates += 1
  else
    failures << [s, mine, want]
  end
end

if failures.empty?
  puts "GATE-A[en]: PASS — elements identical for #{gates}/#{corpus.size} strings"
else
  puts "GATE-A[en]: FAIL — #{failures.size}/#{corpus.size} strings diverge"
  failures.first(3).each do |s, mine, want|
    puts "  #{s.inspect}"
    puts "    mine: #{mine.inspect[0, 120]}"
    puts "    want: #{want.inspect[0, 120]}"
  end
end
exit(failures.empty? ? 0 : 1)
