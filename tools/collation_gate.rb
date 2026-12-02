# frozen_string_literal: true

# The gate: the harness's sort must match the oracle's order. v1 gate =
# en (the ROOT tailoring is empty per UTS#35 — en is root); de/fr
# mismatch classes drive the tailoring engine (their tailorings apply
# AE<<ä style deltas the v1 harness does not carry yet).

require "json"
require_relative "collation_harness"

root = JSON.parse(File.read(File.expand_path("../data/collation/root.json", __dir__)))
comparator = Collation::Comparator.new(root)

LOCALES = (ENV["ORACLE_LOCALES"] || "en,de,fr").split(",")
work = File.expand_path("../.collation-work", __dir__)

LOCALES.each do |locale|
  oracle = JSON.parse(File.read(File.join(work, "oracle-#{locale}.json")))
  mine = comparator.sort(oracle) # sort the oracle's own corpus set
  same = mine == oracle
  if same
    puts "GATE[#{locale}]: PASS — order identical (#{oracle.size} strings)"
  else
    # first divergence index
    idx = mine.each_index.find { |i| mine[i] != oracle[i] }
    puts "GATE[#{locale}]: FAIL — first divergence at #{idx}"
    puts "  oracle: #{oracle[idx].inspect} … #{oracle[idx + 1].inspect}"
    puts "  mine:   #{mine[idx].inspect} … #{mine[idx + 1].inspect}"
    ka = comparator.sort_key(oracle[idx]).unpack1("H*")
    kb = comparator.sort_key(oracle[idx + 1]).unpack1("H*")
    puts "  keys:   #{ka[0, 40]} vs #{kb[0, 40]}"
  end
end
