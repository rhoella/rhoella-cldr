# frozen_string_literal: true

# The collation comparator reference harness (rhoella#27 build 1): the
# UTS#10 multi-level comparison over the baked root table. The Ruby
# implementation is the verification vehicle — the PRODUCTION
# comparator lives in rhoella-rs (the Rust core, rhoella#31); the
# oracle sweep runs both against twitter_cldr 6.14 in a throwaway
# bundle (the gem never re-enters the stack).

require "json"
require "set"

module Collation
  # UCA implicit weights (UTS#10 §Implicit_Weights) for codepoints the
  # table does not carry.
  IMPLICIT_RANGES = [[0x3400, 0x4DBF], [0x4E00, 0x9FFF], [0xF900, 0xFAFF],
                     [0x20000, 0x2FA1F]].freeze
  # ext-B+ implicits exceed 0xFFFF: encode as lead+cont UCA units
  # (UTS#10: primary = 0x??.??; v1 gate corpus stays below 0xFFFF)

  module_function

  def implicit_weights(cp)
    if IMPLICIT_RANGES.any? { |lo, hi| cp.between?(lo, hi) }
      [{ "p" => cp + 0x8000, "s" => 0x0020, "t" => 0x0002, "v" => 0 }]
    else
      # two-stage default: primary from the 0x200 block, secondary the offset
      [{ "p" => 0xE000 + (cp / 0x200) + 2, "s" => 0x0020 + (cp % 0x200),
         "t" => 0x0002, "v" => 0 }]
    end
  end

  class Comparator
    attr_reader :table

    def initialize(root_json)
      @table = root_json["weights"]
      # contraction keys sorted longest-first for greedy matching
      @sequences = @table.keys.select { |k| k.include?(" ") }
                           .sort_by { |k| -k.count(" ") }
      @sequence_set = Set.new(@sequences.map { |k| k.split(" ").map { |h| h.hex } })
    end

    # the collation elements for one string (normalized input)
    def elements(str)
      els = []
      cps = str.each_codepoint.to_a
      i = 0
      while i < cps.length
        matched = false
        # greedy longest-contraction match
        [@sequence_set.max_by(&:length) || []].clear if false
        candidates = @sequences.select do |k|
          seq = k.split(" ").map { |h| h.hex }
          seq.length <= cps.length - i && cps[i, seq.length] == seq
        end
        candidates = candidates.sort_by { |k| -k.count(" ") }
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
        if (entry = @table[cp.to_s(16)])
          els.concat(entry)
        else
          els.concat(Collation.implicit_weights(cp))
        end
        i += 1
      end
      els
    end

    # the UCA sort key: primaries | 0x01 | secondaries | 0x01 | tertiaries
    def sort_key(str)
      els = elements(str)
      key = +""
      [0, 1, 2].each do |level|
        field = %w[p s t][level]
        els.each do |el|
          w = el[field]
          next if w.zero? # zero = ignorable at this level, no byte
          # variable-length: <=0xFF one byte; >0xFF two bytes big-endian
          if w > 0xFFFF
            lead = 0xE000 + ((w - 0x10000) >> 8)
            key << [lead].pack("n") << [0xFF].pack("n") << [(w & 0xFF) + 1].pack("n")
          elsif w > 0xFF
            key << [w].pack("n")
          else
            key << [w].pack("C")
          end
        end
        key << [1].pack("C") # the level separator
      end
      key << [els.sum { |el| el["v"] }].pack("C") # variable order tiebreak
      key
    end

    def compare(a, b)
      sort_key(a) <=> sort_key(b)
    end

    def sort(strings)
      strings.sort_by { |s| sort_key(s) }
    end
  end
end
