#!/usr/bin/env ruby
# frozen_string_literal: true

# The one-command re-bake driver (rhoella/rhoella#263): runs the full
# offline bake pipeline for the pinned CLDR release in its canonical
# order — bake_cldr.rb first (it writes manifest.json), then every
# family bake (each merges its artifacts into the manifest), then the
# delta (bake_delta.rb, against the committed delta's "from" release),
# the crate payload and the seal verification.
#
#   ruby tools/bake_all.rb            # bake, verify, then require a clean diff
#   ruby tools/bake_all.rb --report   # also print the delta summary
#   ruby tools/bake_all.rb --no-check # skip the clean-diff gate (a real re-bake)
#
# The reproducibility gate: after the run, `git status --porcelain --
# data rust/payload.tar.zst` must be empty — a re-bake of the pinned
# release reproduces the committed seal byte for byte. CI runs this on
# a schedule (.github/workflows/bake-repro.yml).

require "json"

ROOT = File.expand_path("..", __dir__)
Dir.chdir(ROOT)

CHECK = !ARGV.include?("--no-check")
REPORT = ARGV.include?("--report")

RESERVED = %w[bake_cldr.rb bake_delta.rb bake_crate_payload.rb bake_all.rb].freeze
LEAD = %w[bake_cldr.rb].freeze
# bake_delta runs TWICE: the first run lists the just-dropped delta.json
# entry under removed (the manifest was rebuilt from scratch); the second
# settles the delta against the settled manifest.
TAIL = %w[bake_delta.rb bake_delta.rb bake_crate_payload.rb].freeze

tools = Dir.glob("tools/bake_*.rb").map { |path| File.basename(path) }.sort - RESERVED
steps = LEAD + tools + TAIL

steps.each_with_index do |step, index|
  puts "[#{index + 1}/#{steps.size}] #{step}"
  raise "#{step} failed" unless system("ruby", File.join("tools", step))
end

puts "[verify] verify_cldr.rb"
raise "verify_cldr.rb failed" unless system("ruby", "tools/verify_cldr.rb")

if REPORT
  delta = JSON.parse(File.read("data/delta.json"))
  artifacts = delta["artifacts"]
  puts "delta vs #{delta['from']}: +#{artifacts['added'].size} " \
       "-#{artifacts['removed'].size} ~#{artifacts['changed'].size}"
  (artifacts["added"] + artifacts["removed"] + artifacts["changed"]).uniq.each do |path|
    puts "  #{path}"
  end
end

if CHECK
  dirty = `git status --porcelain -- data rust/payload.tar.zst`.lines.map(&:chomp)
  # The payload's compressed bytes depend on the zstd CLI version: when it is
  # the only dirty path, the decompressed tar is the contract (payload_check).
  payload_only = !dirty.empty? && dirty.all? { |line| line.strip.end_with?("rust/payload.tar.zst") }
  if payload_only && system("ruby", File.join("tools", "payload_check.rb"))
    puts "bake reproduction: clean (data/ matches; the payload tar matches — zstd CLI version differs)"
    dirty = []
  end
  if dirty.empty?
    puts "bake reproduction: clean (data/ and rust/payload.tar.zst match the committed tree)"
  else
    warn "bake reproduction differs from the committed tree:"
    dirty.each { |line| warn "  #{line}" }
    exit 1
  end
end
