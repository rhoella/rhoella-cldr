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
  # UTS#10 Table 16 implicit weights (two collation elements
  # [.AAAA.0020.0002][.BBBB.0000.0000]) for codepoints the table does
  # not carry. Rows apply to ASSIGNED code points only (the generator
  # sends unassigned cps — e.g. U+3400, noncharacters — to the
  # Unassigned row). The Tangut row spans the whole Tangut script
  # (17000-18AFF + the Supplement) per the file's own ordering.
  # the Table-16 "Core Han" row covers ONLY the CJK_Unified_Ideographs
  # (4E00-9FFF) and CJK_Compatibility_Ideographs (F900-FAFF) blocks;
  # ext-A (3400-4DB5) is "All other Han" (the file's own FA29/3400
  # ordering proves it)
  HAN_CORE_RANGES = [[0x4E00, 0x9FFF], [0xF900, 0xFAFF]].freeze
  HAN_OTHER_RANGES = [[0x3400, 0x4DBF], [0x20000, 0x2FA1F], [0x30000, 0x3134F],
                      [0x31350, 0x323AF]].freeze

  module_function

  def assigned?(cp, ranges)
    idx = ranges.bsearch_index { |(lo, _hi)| lo > cp }
    return false if idx.nil?

    lo, hi = ranges[idx - 1]
    cp >= lo && cp <= hi
  end

  # the AAAA/BBBB primary pair per Table 16
  def implicit_primaries(cp, assigned)
    in_han_core = HAN_CORE_RANGES.any? { |lo, hi| cp.between?(lo, hi) }
    in_han_other = HAN_OTHER_RANGES.any? { |lo, hi| cp.between?(lo, hi) }
    if !assigned
      [0xFBC0 + (cp >> 15), (cp & 0x7FFF) | 0x8000]
    elsif cp.between?(0x17000, 0x18AFF) || cp.between?(0x18D00, 0x18D0F)
      [0xFB00, (cp - 0x17000) | 0x8000] # Tangut (whole script)
    elsif cp.between?(0x18B00, 0x18CFF)
      [0xFB03, (cp - 0x18B00) | 0x8000] # Khitan Small Script
    elsif cp.between?(0x1B170, 0x1B2FF)
      [0xFB02, (cp - 0x1B170) | 0x8000] # Nushu
    elsif cp.between?(0x18E00, 0x18F8F)
      [0xFB04, (cp - 0x18E00) | 0x8000] # Jurchen
    elsif in_han_core
      [0xFB40 + (cp >> 15), (cp & 0x7FFF) | 0x8000] # core Han
    elsif in_han_other
      [0xFB80 + (cp >> 15), (cp & 0x7FFF) | 0x8000] # other Han
    else
      [0xFBC0 + (cp >> 15), (cp & 0x7FFF) | 0x8000] # other assigned
    end
  end

  def implicit_weights(cp, assigned: true)
    aaaa, bbbb = implicit_primaries(cp, assigned)
    [{ "p" => aaaa, "s" => 0x0020, "t" => 0x0002, "v" => 0 },
     { "p" => bbbb, "s" => 0x0000, "t" => 0x0000, "v" => 0 }]
  end

  # per-codepoint canonical decomposition (NFD's expansion half, no
  # reordering) — memoized
  def decompose(cp)
    @decompose ||= {}
    @decompose[cp] ||= [cp].pack("U*").unicode_normalize(:nfd).each_codepoint.to_a
  end

  def ccc(cp, comparator)
    comparator.combining_class ? comparator.combining_class.call(cp) : 0
  end

  # stable canonical ordering of a non-starter run (UTS#15: swap
  # adjacent marks only while both ccc are nonzero and inverted)
  def canonical_sort!(cps, range, comparator)
    segment = cps[range]
    order = segment.each_index.sort_by { |j| ccc(segment[j], comparator) }
    cps[range] = order.map { |j| segment[j] }
  end

  class Comparator
    attr_reader :table

    def initialize(root_json)
      @table = root_json["weights"]
      @assigned_ranges = root_json["assigned_ranges"] || []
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
      # per-cp canonical decomposition (NFD's expansion half); surrogates
      # have no decompositions and pack to invalid UTF-8 — pass through
      cps = if cps.any? { |c| c >= 0xD800 && c <= 0xDFFF }
              cps.dup
            else
              cps.flat_map { |cp| Collation.decompose(cp) }
            end
      i = 0
      while i < cps.length
        # the combining cluster: the head (a ccc-0 starter or a mark at
        # the string/segment start) plus its following mark run (nonzero
        # ccc); a ccc-0 code point of ANY category ends the run. The
        # reorderable range (the run, plus a mark head) is canonically
        # reordered BEFORE matching — canonical equivalence demands
        # permuted clusters weigh identically
        j = i + 1
        j += 1 while j < cps.length && !Collation.ccc(cps[j], self).zero?
        head_is_mark = !Collation.ccc(cps[i], self).zero?
        lo = head_is_mark ? i : i + 1
        Collation.canonical_sort!(cps, lo...j, self) if j > lo

        matched = false
        sequences_for(cps[i]).each do |k|
          consumed = match_contraction(k, cps, i, cps.length)
          next unless consumed

          emit_contractions(els, k, consumed)
          i = consumed[:pos]
          matched = true
          break
        end
        unless matched
          # a mark head participates in the reorder-rewalk below — it is
          # NOT emitted here
          emit_own(els, cps[i]) unless head_is_mark
          # no contraction at the head: the mark run is re-walked with
          # contraction attempts at each mark (the Tibetan subjoined
          # clusters); unmatched marks weigh individually — same-ccc
          # permutations then compare equal, as canonical equivalence
          # requires
          rewalk_end = j
          if j > lo
            m = lo
            while m < j
              consumed = nil
              sequences_for(cps[m]).each do |k|
                consumed = match_contraction(k, cps, m, cps.length)
                break if consumed
              end
              if consumed
                emit_contractions(els, consumed[:key], consumed)
                rewalk_end = consumed[:pos] if consumed[:pos] > rewalk_end
                m = consumed[:pos]
              else
                emit_own(els, cps[m])
                m += 1
              end
            end
          end
          i = rewalk_end
        end
      end
      els
    end

    def emit_contractions(els, key, consumed)
      els.concat(@table[key])
      consumed[:skipped].each do |c|
        entry = @table[c.to_s(16)]
        els.concat(entry || Collation.implicit_weights(c))
      end
    end

    def emit_own(els, cp)
      if (entry = @table[cp.to_s(16)])
        els.concat(entry)
      else
        els.concat(Collation.implicit_weights(
          cp, assigned: Collation.assigned?(cp, @assigned_ranges)
        ))
      end
    end

    # one contraction-candidate match attempt over cps[i...] (bounded by
    # the array end; UTS#10 S2.1.2 + D33/D34): the starter must match
    # exactly; each following tail must be a non-starter (ccc != 0) to
    # be sought discontiguously — a ccc-0 tail (e.g. U+00B7 in the l·
    # contraction, U+09BE, U+0B56) matches CONTIGUOUSLY only. While
    # seeking a tail, a non-matching intervening mark is skipped iff
    # its ccc is nonzero AND differs from the sought tail's ccc (a
    # same-ccc mark blocks, as does any ccc-0 code point). Skipped
    # marks' elements follow the contraction's elements, in input
    # order. Returns { key:, pos:, skipped: } or nil.
    def match_contraction(key, cps, i, bound)
      seq = key.split(" ").map { |h| h.hex }
      pos = i + 1
      skipped = []
      seq[1..].each do |expected|
        seek_ccc = Collation.ccc(expected, self)
        seek = !seek_ccc.zero?
        found = false
        while pos < bound
          c = cps[pos]
          if c == expected
            found = true
            pos += 1
            break
          elsif seek && (ccc2 = Collation.ccc(c, self)) != 0 && ccc2 != seek_ccc
            skipped << c
            pos += 1
          else
            break
          end
        end
        return nil unless found
      end
      { key: key, pos: pos, skipped: skipped }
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

    # the UCA comparison runs on the ELEMENT STREAMS, level by level —
    # the byte encoding above cannot represent DUCET primaries >= 0xFF00
    # (the shifted form wraps at 0xFF+1), so keys serve the API only;
    # pairwise order always goes through the elements
    def weight_stream(els, level)
      field = %w[p s t][level]
      els.filter_map { |el| el[field] }.reject(&:zero?)
    end

    def compare(a, b)
      compare_cps(a.each_codepoint.to_a, b.each_codepoint.to_a)
    end

    def compare_cps(a, b)
      ea = elements_cps(a)
      eb = elements_cps(b)
      [0, 1, 2].each do |level|
        wa = weight_stream(ea, level)
        wb = weight_stream(eb, level)
        return wa <=> wb unless wa == wb
      end
      ea.sum { |el| el["v"] } <=> eb.sum { |el| el["v"] }
    end

    def sort(strings)
      strings.sort_by { |s| sort_key(s) }
    end
  end
end
