# frozen_string_literal: true

# Dry-run the full bake pipeline for a candidate CLDR release WITHOUT
# touching the working tree (rhoella/rhoella-cldr#178).
#
# The script creates a scratch git worktree at HEAD, runs
# `tools/bake_all.rb --no-check --report` there with CLDR_RELEASE=<REL>
# and the offline caches, and reports what would change: the
# delta.json summary (+added / -removed / ~changed artifacts), the
# worktree's `git status` over data/ + rust/payload.tar.zst, and the
# re-baked payload size. The real checkout is never modified; the
# worktree is removed afterwards unless --keep (or the bake failed).
#
#   CLDR_RELEASE=50.0.0 ruby tools/cldr_dry_run.rb
#   ruby tools/cldr_dry_run.rb --release 50.0.0 --out cldr50-dry-run.json
#   ruby tools/cldr_dry_run.rb --release 50.0.0 --plan    # steps + fetch hints only
#
# The sources must be in the offline cache first (the bake-repro
# workflow downloads them): cldr-<REL>-json-full.zip (the
# unicode-org/cldr-json release asset), cldr-common-<major.minor>.zip
# (unicode.org/Public/cldr/), rgScope-<REL>.xml, the UCD tables (see
# tools/bake_unicode_properties.rb's pins), allkeys.txt and
# UnicodeData.txt (tools/bake_collation.rb, UCA pin). --plan prints the
# URLs for the release. The collation bake needs the moxml + nokogiri
# gems (see .github/workflows/bake-repro.yml).
#
# Report-only for the repo: nothing is committed, no branch moves and
# the main checkout stays untouched. This is a local/owner tool — CI
# never runs it (the offline caches are not on CI).

require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "shellwords"
require "tmpdir"

require_relative "cache_dir"

ROOT = File.expand_path("..", __dir__) unless defined?(ROOT)

module CldrDryRun
  module_function

  def pin(text = File.read(File.join(ROOT, "tools", "bake_cldr.rb")))
    match = /CLDR_RELEASE\s*=\s*ENV\.fetch\(\s*"CLDR_RELEASE",\s*"([^"]+)"\s*\)/.match(text)
    raise "no CLDR_RELEASE pin found in tools/bake_cldr.rb" unless match

    match[1]
  end

  # "50.0.0" -> "50.0"; "50.1.0" -> "50.1"; "49.1.0" -> "49.1".
  def major_minor(release)
    parts = release.to_s.split(".")
    "#{parts[0]}.#{parts[1] || '0'}"
  end

  def major(release)
    release.to_s.split(".").first
  end

  # The source URLs a candidate release needs (mirroring bake-repro.yml).
  def source_urls(release)
    mm = major_minor(release)
    {
      json_zip: "https://github.com/unicode-org/cldr-json/releases/download/" \
                "#{release}/cldr-#{release}-json-full.zip",
      common_zip: "https://unicode.org/Public/cldr/#{mm}/cldr-common-#{mm}.zip",
      rg_scope: "https://raw.githubusercontent.com/unicode-org/cldr/release-#{major(release)}/" \
                "common/supplemental/rgScope.xml",
      ucd: "https://www.unicode.org/Public/<unicode>/ucd/ (the release's Unicode version — " \
           "update the pins in tools/bake_unicode_properties.rb deliberately)",
      uca: "https://www.unicode.org/Public/<uca>/uca/allkeys.txt and " \
           "https://www.unicode.org/Public/<uca>/ucd/UnicodeData.txt (the release's UCA version — " \
           "tools/bake_collation.rb's UCA_VERSION)",
    }
  end

  # The cache files a release needs, checked as a preflight (warnings only).
  def cache_missing(release, cldr_cache:, collation_cache:)
    mm = major_minor(release)
    missing = []
    unless File.exist?(File.join(cldr_cache, "cldr-json-#{release}")) ||
           File.exist?(File.join(cldr_cache, "cldr-#{release}-json-full.zip"))
      missing << File.join(cldr_cache, "cldr-#{release}-json-full.zip")
    end
    unless Dir.glob(File.join(cldr_cache, "cldr-common-#{mm}*.zip")).any? ||
           File.directory?(File.join(cldr_cache, "cldr-common-#{mm}"))
      missing << File.join(cldr_cache, "cldr-common-#{mm}.zip")
    end
    missing << File.join(cldr_cache, "rgScope-#{release}.xml") unless File.exist?(File.join(cldr_cache, "rgScope-#{release}.xml"))
    missing << File.join(collation_cache, "allkeys.txt") unless File.exist?(File.join(collation_cache, "allkeys.txt"))
    missing << File.join(collation_cache, "UnicodeData.txt") unless File.exist?(File.join(collation_cache, "UnicodeData.txt"))
    missing
  end

  def plan_lines(release, pinned, cldr_cache, collation_cache)
    urls = source_urls(release)
    lines = []
    lines << "CLDR dry run — CLDR_RELEASE=#{release} (pinned #{pinned})"
    lines << ""
    lines << "What it will do (in a scratch git worktree at HEAD; the checkout stays untouched):"
    lines << "  1. git worktree add --detach <tmp>/worktree HEAD"
    lines << "  2. CLDR_RELEASE=#{release} ruby tools/bake_all.rb --no-check --report   (in the worktree)"
    lines << "     — every bake tool, bake_delta twice, bake_crate_payload, verify_cldr.rb"
    lines << "  3. git status -- data rust/payload.tar.zst; read data/delta.json; print the change summary"
    lines << "  4. remove the worktree (unless --keep or the bake failed)"
    lines << ""
    lines << "Caches: CLDR_CACHE=#{cldr_cache}"
    lines << "        COLLATION_CACHE=#{collation_cache}"
    missing = cache_missing(release, cldr_cache: cldr_cache, collation_cache: collation_cache)
    if missing.empty?
      lines << "Preflight: the caches carry the sources for #{release}."
    else
      lines << "Preflight: #{missing.length} source(s) missing from the caches:"
      missing.each { |path| lines << "  - #{path}" }
    end
    lines << ""
    lines << "Sources to fetch for CLDR #{release} (mirroring .github/workflows/bake-repro.yml):"
    lines << "  json:      #{urls[:json_zip]}"
    lines << "  common:    #{urls[:common_zip]}"
    lines << "  rgScope:   #{urls[:rg_scope]}"
    lines << "  UCD:       #{urls[:ucd]}"
    lines << "  UCA:       #{urls[:uca]}"
    lines << "  gems (collation bake): gem install moxml -v 0.6.64 --no-document && gem install nokogiri -v 1.19.7 --no-document"
    lines
  end

  # Parses `git status --porcelain -- data rust/payload.tar.zst` into
  # added / modified / removed artifact paths.
  def classify_status(lines)
    added = []
    modified = []
    removed = []
    lines.each do |line|
      next if line.strip.empty?

      code = line[0, 2]
      path = line[3..].to_s.strip
      path = path.split(" -> ").last if path.include?(" -> ")
      if code.include?("?")
        added << path
      elsif code.include?("D")
        removed << path
      else
        modified << path
      end
    end
    { added: added.sort, modified: modified.sort, removed: removed.sort }
  end

  def render_markdown(report)
    lines = []
    lines << "## CLDR dry run — CLDR_RELEASE=#{report[:release]} (pinned #{report[:pinned]})"
    lines << ""
    lines << "- bake_all: #{report[:ok] ? 'OK' : 'FAILED'} (bake, delta, payload and verify_cldr.rb inside)"
    lines << "- worktree changes: #{report[:files].length} file(s) under data/ + payload " \
             "(+#{report[:added].length} new, ~#{report[:modified].length} modified, -#{report[:removed].length} removed)"
    if report[:delta]
      delta = report[:delta]
      lines << "- delta.json: from #{delta['from'].inspect} → to #{delta['to'].inspect}: " \
               "+#{delta.dig('artifacts', 'added')&.length.to_i} added, " \
               "-#{delta.dig('artifacts', 'removed')&.length.to_i} removed, " \
               "~#{delta.dig('artifacts', 'changed')&.length.to_i} changed"
      %w[added removed changed].each do |kind|
        list = delta.dig("artifacts", kind) || []
        next if list.empty?

        shown = list.first(40)
        lines << "  - #{kind}: #{shown.join(', ')}#{list.length > shown.length ? ", … (#{list.length - shown.length} more)" : ''}"
      end
    end
    lines << "- payload: #{report[:payload_bytes]} bytes" if report[:payload_bytes]
    lines << "- worktree: #{report[:worktree_kept] ? "kept at #{report[:worktree_kept]}" : 'removed'}"
    lines << ""
    lines << (report[:ok] ? "Dry run OK — nothing in the checkout changed." : "Dry run FAILED — see the log tail below.")
    lines.join("\n") + "\n"
  end
end

if $PROGRAM_NAME == __FILE__
  release = ENV["CLDR_RELEASE"].to_s.empty? ? nil : ENV["CLDR_RELEASE"]
  plan = false
  keep = false
  verbose = false
  out = nil
  args = ARGV.dup
  until args.empty?
    case (arg = args.shift)
    when "--release" then release = args.shift or abort("--release needs a version (e.g. 50.0.0)")
    when "--plan" then plan = true
    when "--keep" then keep = true
    when "--verbose" then verbose = true
    when "--out" then out = args.shift or abort("--out needs a FILE")
    when "--help", "-h"
      puts "usage: ruby tools/cldr_dry_run.rb --release REL [--plan] [--keep] [--verbose] [--out FILE]"
      exit 0
    else
      abort("unknown argument #{arg.inspect} (usage: ruby tools/cldr_dry_run.rb --release REL [--plan] [--keep] [--verbose] [--out FILE])")
    end
  end
  abort("--release REL (or CLDR_RELEASE=<REL>) is required — e.g. --release 50.0.0") unless release

  pinned = CldrDryRun.pin
  cldr_cache = RhoellaCache.subdir("cldr", env_var: "CLDR_CACHE", legacy_dir: File.join(ROOT, ".cldr-cache"))
  collation_cache = RhoellaCache.subdir("collation", env_var: "COLLATION_CACHE",
                                                      legacy_dir: File.join(ROOT, ".collation-work"))

  if plan
    puts CldrDryRun.plan_lines(release, pinned, cldr_cache, collation_cache)
    exit 0
  end

  missing = CldrDryRun.cache_missing(release, cldr_cache: cldr_cache, collation_cache: collation_cache)
  unless missing.empty?
    warn "warning: #{missing.length} source(s) missing from the caches (the bake may download or fail):"
    missing.each { |path| warn "  - #{path}" }
    warn "run with --plan for the fetch URLs"
  end

  tmp = Dir.mktmpdir("rhoella-cldr-dry-")
  worktree = File.join(tmp, "worktree")
  worktree_registered = false
  begin
    _, add_err, add_status = Open3.capture3("git", "-C", ROOT, "worktree", "add", "--detach", worktree, "HEAD")
    raise "git worktree add failed: #{add_err.strip}" unless add_status.success?

    worktree_registered = true

    env = {
      "CLDR_RELEASE" => release,
      "CLDR_CACHE" => cldr_cache,
      "COLLATION_CACHE" => collation_cache,
    }
    env["RHOELLA_CACHE_DIR"] = ENV["RHOELLA_CACHE_DIR"] if ENV["RHOELLA_CACHE_DIR"]

    log = +""
    ok = false
    Open3.popen2e(env, RbConfig.ruby, "tools/bake_all.rb", "--no-check", "--report", chdir: worktree) do |stdin, stdout, wait|
      stdin.close
      stdout.each_line do |line|
        log << line
        $stdout.print(line) if verbose
      end
      ok = wait.value.success?
    end

    files = []
    status_out, = Open3.capture3("git", "-C", worktree, "status", "--porcelain", "--", "data", "rust/payload.tar.zst")
    files = status_out.lines.map(&:chomp) unless status_out.empty?
    classified = CldrDryRun.classify_status(files)
    delta = begin
      JSON.parse(File.read(File.join(worktree, "data", "delta.json")))
    rescue StandardError
      nil
    end
    payload = File.join(worktree, "rust", "payload.tar.zst")
    payload_bytes = File.exist?(payload) ? File.size(payload) : nil

    keep_worktree = keep || !ok
    report = {
      release: release,
      pinned: pinned,
      ok: ok,
      files: files,
      added: classified[:added],
      modified: classified[:modified],
      removed: classified[:removed],
      delta: delta && { "from" => delta["from"], "to" => delta["to"], "artifacts" => delta["artifacts"] },
      payload_bytes: payload_bytes,
      worktree_kept: keep_worktree ? worktree : nil,
    }
    print CldrDryRun.render_markdown(report)
    unless ok
      warn "\n--- bake_all log (last 40 lines) ---"
      warn log.lines.last(40).join
    end
    if out
      File.write(out, JSON.pretty_generate(report) + "\n")
      puts "wrote #{out}"
    end

    unless keep_worktree
      _o, _e, st = Open3.capture3("git", "-C", ROOT, "worktree", "remove", "--force", worktree)
      warn "warning: worktree remove failed: #{_e.strip}" unless st.success?
      worktree_registered = false
      FileUtils.rm_rf(tmp)
    end

    if keep_worktree
      puts "worktree kept at #{worktree} (inspect, then: git -C #{ROOT} worktree remove --force #{worktree})"
    end
    exit(ok ? 0 : 1)
  rescue StandardError => e
    warn "dry run error: #{e.class}: #{e.message}"
    warn "worktree left at #{worktree} (remove with: git -C #{ROOT} worktree remove --force #{worktree})" if worktree_registered
    exit 1
  end
end
