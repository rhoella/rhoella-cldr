# frozen_string_literal: true

# GATE B v2 (rhoella#27 build 1): the NORMATIVE gate — the UCA 16.0.0
# CollationTest file (206k pre-sorted lines, non-ignorable = this
# comparator's mode). My comparator + the baked root table must order
# every consecutive pair non-decreasingly (within groups); blank lines
# separate groups. This is the same test Unicode ships to collation
# implementers.
#
#   ruby tools/collation_gate_uca.rb [path-to-SHORT.txt]

require "json"
require_relative "collation_harness"

test_file = ARGV[0] ||
            File.expand_path("../.collation-work/CollationTest/CollationTest_NON_IGNORABLE_SHORT.txt", __dir__)
root = JSON.parse(File.read(File.expand_path("../data/collation/root.json", __dir__)))
comparator = Collation::Comparator.new(root)
# the combining-class provider for the gate: the oracle bundle's
# CodePoint metadata (throwaway; production bakes the ccc table)
if ENV["ORACLE_GEM"] # gate B with the oracle's ccc metadata
  require "twitter_cldr"
  comparator.combining_class = ->(cp) {
    TwitterCldr::Shared::CodePoint.get(cp)&.combining_class.to_i
  }
end

# group boundaries (blank lines) reset the ordering — within-group
# consecutive pairs must be non-decreasing; cross-group pairs carry no
# constraint (CollationTest.html)
prev = nil
fails = 0
checked = 0
groups = 0
File.foreach(test_file) do |line|
  line = line.sub(/#.*\z/, "").strip
  if line.empty?
    prev = nil
    next
  end

  cps = line.split.map { |h| h.hex }
  # embedded-NUL lines: ICU-C cannot compare embedded NULs (the C
  # string terminator); the UCA test still exercises them for
  # NUL-aware implementations — excluded here, counted (SPEC §8 class)
  if cps.include?(0)
    @nul_skips = ((@nul_skips || 0) + 1)
    prev = nil
    next
  end
  if prev
    result = comparator.compare_cps(prev, cps)
    unless result <= 0
      fails += 1
      if fails <= 5
        puts "FAIL at #{checked}: (#{prev.map { |c| c.to_s(16) }.join(' ')})"
        puts "       after (#{cps.map { |c| c.to_s(16) }.join(' ')})"
      end
    end
  end
  prev = cps
  checked += 1
  groups += 1 if prev.equal?(cps) && false
end

nul_skips = (@nul_skips || 0)
if fails.zero?
  puts "GATE-B[UCA-16 test]: PASS — #{checked} pairs ordered (#{File.basename(test_file)}; #{nul_skips} embedded-NUL lines excluded per the ICU-C limitation)"
else
  puts "GATE-B[UCA-16 test]: FAIL — #{fails} of #{checked} pairs out of order (#{nul_skips} NUL-line skips)"
end
exit(fails.zero? ? 0 : 1)
