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
      # contraction keys indexed by FIRST codepoint, longest-first —
      # the greedy match then scans only that bucket
      @sequences = @table.keys.select { |k| k.include?(" ") }
                         .group_by { |k| k.split(" ").first.hex }
                         .transform_values { |ks| ks.sort_by { |k| -k.count(" ") } }
    end

    def sequences_for(cp)
      @sequences[cp] || []
    end

    # the collation elements for one string (normalized input)
    def elements(str)
      elements_cps(str.unicode_normalize(:nfd).each_codepoint.to_a)
    end

    # the codepoint-array path: normalized (NFD applies canonical
    # reordering — the UCA test file deliberately contains unreordered
    # combining sequences that must compare equal to their reordered form)
    # combining-class provider, injectable (the gate supplies the
    # oracle's; production supplies the dictionaries-baked table)
    attr_accessor :combining_class

    def elements_cps(cps)
      els = []
      cps = cps.pack("U*").unicode_normalize(:nfd).each_codepoint.to_a
      i = 0
      while i < cps.length
        matched = false
        candidates = sequences_for(cps[i])
        candidates.each do |k|
          seq = k.split(" ").map { |h| h.hex }
          next unless seq.length <= cps.length - i && cps[i, seq.length] == seq

          # the ICU/tr10 §4.2 prefix + non-starter rule: extend the
          # contraction across FOLLOWING non-starters (skipping
          # intervening ones), blocked when a starter or an already-used
          # combining class appears
          key = k
          j = i + seq.length
          used = {}
          while j < cps.length
            cp_j = cps[j]
            ccc = @combining_class ? @combining_class.call(cp_j) : 0
            break if ccc.zero? || used[ccc]

            used[ccc] = true
            if (longer = @table["#{key} #{cp_j.to_s(16)}"])
              key = "#{key} #{cp_j.to_s(16)}"
              j += 1
            else
              # no continuation at this non-starter: LEAVE it unconsumed
              # (ICU breaks the contraction chain here — the outer loop
              # then weighs the non-starter separately)
              break
            end
          end

          els.concat(@table[key])
          i = j
          matched = true
          break
        end
        next if matched

        cp = cps[i]
        if (entry = @table[cp.to_s(16)])
          els.concat(entry)
          i += 1
        else
          els.concat(Collation.implicit_weights(cp))
          i += 1
        end
      end
      els
    end

    # the UCA sort key: primaries | 0x01 | secondaries | 0x01 | tertiaries
    def sort_key(str)
      sort_key_cps(str.each_codepoint.to_a)
    end

    def sort_key_cps(cps)
      els = elements_cps(cps)
      key = +""
      [0, 1, 2].each do |level|
        field = %w[p s t][level]
        els.each do |el|
          w = el[field]
          next if w.zero? # zero = ignorable at this level, no byte
          # variable-length with the shifted two-byte form: 1-byte
          # weights carry high byte 0x01, 2-byte weights hi+1 (>= 0x02)
          # — every 2-byte form sorts above every 1-byte form (the
          # zero-low-byte weights, e.g. secondary 0x0100, stay ordered)
          if w > 0xFFFF
            lead = 0xE000 + ((w - 0x10000) >> 8)
            key << [lead].pack("n") << [0xFF].pack("n") << [(w & 0xFF) + 1].pack("n")
          elsif w > 0xFF
            key << [(w >> 8) + 1].pack("C") << [w & 0xFF].pack("C")
          else
            key << [1].pack("C") << [w].pack("C")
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

    def compare_cps(a, b)
      sort_key_cps(a) <=> sort_key_cps(b)
    end

    def sort(strings)
      strings.sort_by { |s| sort_key(s) }
    end
  end
end
