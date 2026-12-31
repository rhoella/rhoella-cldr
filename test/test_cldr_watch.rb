# frozen_string_literal: true

# The CLDR upstream-watch and dry-run tool tests (tools/cldr_upstream_watch.rb,
# tools/cldr_dry_run.rb; rhoella/rhoella-cldr#178): the pin parse, the
# watched major, the version comparator, the release-page draft parser,
# the source-family scan, the snapshot-detection rules, the dry-run plan
# and status classifier and the report rendering — all offline.
#
#   ruby test/test_cldr_watch.rb

require "json"
require "tmpdir"
require_relative "test_helper"

REPO = TestHelper::REPO_ROOT
$LOAD_PATH.unshift(File.join(REPO, "tools"))
require "cldr_upstream_watch"
require "cldr_dry_run"

MANIFEST = JSON.parse(File.read(File.join(REPO, "data", "manifest.json")))

# ---- CldrWatch: the pin and the version rules -------------------------------

check "the pin is the committed release (tools/bake_cldr.rb == manifest)" do
  assert_equal MANIFEST["cldr_release"], CldrWatch.pin
end

check "the watched release is the next major after the pin" do
  assert_equal "50", CldrWatch.target_major("49.1.0")
  assert_equal "51", CldrWatch.target_major("50.0.0")
end

check "parse_version reads final, prerelease, v-prefixed and release-N-M forms" do
  assert_equal({ major: 49, minor: 1, patch: 0, pre: nil }, CldrWatch.parse_version("49.1.0"))
  assert_equal({ major: 50, minor: 0, patch: 0, pre: "BETA1" }, CldrWatch.parse_version("50.0.0-BETA1"))
  assert_equal({ major: 50, minor: 1, patch: 2, pre: nil }, CldrWatch.parse_version("v50.1.2"))
  assert_equal({ major: 49, minor: 1, patch: 0, pre: nil }, CldrWatch.parse_version("release-49-1"))
  assert_equal nil, CldrWatch.parse_version("not-a-version")
end

check "newer? compares numeric triples, finals after pre-releases" do
  assert CldrWatch.newer?("50.0.0-BETA1", "49.1.0")
  assert CldrWatch.newer?("50.0.0", "50.0.0-BETA1")
  assert CldrWatch.newer?("49.2.0", "49.1.0")
  assert CldrWatch.newer?("49.10.0", "49.9.0"), "numeric, not lexical"
  assert !CldrWatch.newer?("49.1.0", "49.1.0")
  assert !CldrWatch.newer?("garbage", "49.1.0")
end

# ---- CldrWatch: the release page state ---------------------------------------

check "a draft release note reads as draft with its placeholder date" do
  html = "<h1>CLDR 50 Release Note &mdash; DRAFT</h1>" \
         "<p>This version is in development, and has not yet been released.</p>" \
         "<table><tr><td>50</td><td>2026-03-XX</td><td>v50</td></tr></table>"
  state = CldrWatch.release_page_state(html)
  assert state[:draft], "draft detected"
  assert_equal "2026-03-XX", state[:date]
  assert state[:placeholder], "placeholder date"
end

check "a released release note reads as released with its date" do
  html = "<h1>CLDR 50 Release Note</h1><p>Released.</p>" \
         "<table><tr><td>50</td><td>2027-03-15</td><td>v50</td></tr></table>"
  state = CldrWatch.release_page_state(html)
  assert !state[:draft], "not a draft"
  assert_equal "2027-03-15", state[:date]
  assert !state[:placeholder], "a concrete date"
end

# ---- CldrWatch: the source families and the snapshot rules ------------------

check "the source-family scan lists the CLDR families and excludes non-families" do
  texts = Dir.glob(File.join(REPO, "tools", "bake_*.rb")).map { |path| File.read(path) }
  families = CldrWatch.source_families(texts)
  %w[cldr-core cldr-dates-full cldr-units-full cldr-rbnf].each do |family|
    assert families.include?(family), "#{family} in #{families.inspect}"
  end
  assert !families.include?("cldr-json"), "cldr-json is not a source family"
  assert !families.include?("cldr-cache"), "cldr-cache is not a source family"

  assert_equal %w[cldr-core cldr-misc-full], CldrWatch.source_families(["a cldr-misc-full b cldr-core c"])
end

check "only released/present/prerelease probe states count as a snapshot" do
  draft = CldrWatch.probe("page", "page", snapshot: true) { { state: "draft", detail: "d" } }
  assert !draft[:snapshot], "a draft page is not a snapshot"
  absent = CldrWatch.probe("branch", "branch", snapshot: true) { { state: "absent", detail: "404" } }
  assert !absent[:snapshot], "an absent ref is not a snapshot"
  present = CldrWatch.probe("branch", "branch", snapshot: true) { { state: "present", detail: "ok" } }
  assert present[:snapshot], "a present ref is a snapshot"
  pre = CldrWatch.probe("npm", "npm", snapshot: true) { { state: "prerelease", detail: "50.0.0-BETA1" } }
  assert pre[:snapshot], "a prerelease is a snapshot"
  err = CldrWatch.probe("x", "x", snapshot: true) { raise "boom" }
  assert_equal "error", err[:state]
  assert !err[:snapshot], "an error never counts as a snapshot"

  assert_equal "error", CldrWatch.github_ref_state(403, "l")[:state], "403 is an error, not absent"
  assert_equal "absent", CldrWatch.github_ref_state(404, "l")[:state]
  assert_equal "present", CldrWatch.github_ref_state(200, "l")[:state]
end

check "the report renders the pinned release, the table and the verdict" do
  report = {
    checked_at: "2027-01-01T00:00:00Z",
    pinned_release: "49.1.0",
    watching_for: "50",
    inventory: { artifacts: 1, baked: 0, locales: 1, bake_tools: 1, source_families: ["cldr-core"],
                 unicode_version: "18.0.0" },
    signals: [
      { id: "release_page", name: "CLDR 50 release note page", state: "draft", detail: "not yet released" },
      { id: "cldr_branch", name: "unicode-org/cldr branch release-50", state: "absent", detail: "HTTP 404" },
    ],
    snapshot_detected: false,
    verdict: "CLDR 50 is not released yet — no snapshot detected (pinned CLDR 49.1.0).",
  }
  markdown = CldrWatch.render_markdown(report)
  assert_match(/Pinned: CLDR \*\*49\.1\.0\*\*/, markdown)
  assert_match(/watching for \*\*CLDR 50\*\*/, markdown)
  assert_match(/\| CLDR 50 release note page \| draft \| not yet released \|/, markdown)
  assert_match(/\*\*Verdict\*\*: CLDR 50 is not released yet/, markdown)
  assert_match(/docs\/cldr50-checklist\.md/, markdown)
end

# ---- CldrDryRun: URLs, plan, status classifier, report -----------------------

check "the dry-run source URLs mirror the bake-repro workflow" do
  urls = CldrDryRun.source_urls("50.0.0")
  assert_equal "https://github.com/unicode-org/cldr-json/releases/download/50.0.0/cldr-50.0.0-json-full.zip",
               urls[:json_zip]
  assert_equal "https://unicode.org/Public/cldr/50.0/cldr-common-50.0.zip", urls[:common_zip]
  assert_match(%r{unicode-org/cldr/release-50/common/supplemental/rgScope\.xml\z}, urls[:rg_scope])
end

check "major_minor and major split the release" do
  assert_equal "50.0", CldrDryRun.major_minor("50.0.0")
  assert_equal "49.1", CldrDryRun.major_minor("49.1.0")
  assert_equal "50", CldrDryRun.major("50.1.0")
end

check "the plan prints the steps, the release and the fetch URLs" do
  lines = CldrDryRun.plan_lines("50.0.0", "49.1.0", "/tmp/no-cldr-cache", "/tmp/no-collation-cache")
  text = lines.join("\n")
  assert_match(/CLDR_RELEASE=50\.0\.0 \(pinned 49\.1\.0\)/, text)
  assert_match(/git worktree add --detach/, text)
  assert_match(/bake_all\.rb --no-check --report/, text)
  assert_match(%r{releases/download/50\.0\.0/cldr-50\.0\.0-json-full\.zip}, text)
  assert_match(/Preflight: \d+ source\(s\) missing/, text)
end

check "the cache preflight lists the missing sources and clears when present" do
  Dir.mktmpdir do |cldr|
    Dir.mktmpdir do |collation|
      missing = CldrDryRun.cache_missing("50.0.0", cldr_cache: cldr, collation_cache: collation)
      assert_equal 5, missing.length, missing.inspect
      File.write(File.join(cldr, "cldr-50.0.0-json-full.zip"), "")
      File.write(File.join(cldr, "cldr-common-50.0.zip"), "")
      File.write(File.join(cldr, "rgScope-50.0.0.xml"), "")
      File.write(File.join(collation, "allkeys.txt"), "")
      File.write(File.join(collation, "UnicodeData.txt"), "")
      assert_equal [], CldrDryRun.cache_missing("50.0.0", cldr_cache: cldr, collation_cache: collation)
    end
  end
end

check "classify_status splits added, modified and removed paths" do
  classified = CldrDryRun.classify_status([
    "?? data/client-coverage.json",
    " M data/date-formats/en.json",
    " D data/old-family.json",
    " M rust/payload.tar.zst",
  ])
  assert_equal ["data/client-coverage.json"], classified[:added]
  assert_equal ["data/date-formats/en.json", "rust/payload.tar.zst"], classified[:modified]
  assert_equal ["data/old-family.json"], classified[:removed]
end

check "the dry-run report renders the delta summary" do
  report = {
    release: "50.0.0", pinned: "49.1.0", ok: true,
    files: [" M data/plural-rules.json"], added: [], modified: ["data/plural-rules.json"], removed: [],
    delta: { "from" => "v0.2.54", "to" => "v0.2.55",
             "artifacts" => { "added" => ["data/new.json"], "removed" => [], "changed" => ["plural-rules.json"] } },
    payload_bytes: 8_000_000, worktree_kept: nil,
  }
  markdown = CldrDryRun.render_markdown(report)
  assert_match(/CLDR_RELEASE=50\.0\.0 \(pinned 49\.1\.0\)/, markdown)
  assert_match(/bake_all: OK/, markdown)
  assert_match(/delta\.json: from "v0\.2\.54" → to "v0\.2\.55": \+1 added, -0 removed, ~1 changed/, markdown)
  assert_match(/payload: 8000000 bytes/, markdown)
  assert_match(/Dry run OK — nothing in the checkout changed\./, markdown)
end

# ---- CLI smoke (offline: --help / --plan only) -------------------------------

check "the watch tool --help exits 0 and prints the usage" do
  out, _err, status = TestHelper.run_tool("cldr_upstream_watch.rb", "--help")
  assert status.success?
  assert_match(/usage: ruby tools\/cldr_upstream_watch\.rb/, out)
end

check "the dry-run tool --plan exits 0 for a candidate release" do
  out, _err, status = TestHelper.run_tool("cldr_dry_run.rb", "--release", "50.0.0", "--plan")
  assert status.success?
  assert_match(/CLDR dry run — CLDR_RELEASE=50\.0\.0/, out)
  assert_match(%r{releases/download/50\.0\.0/cldr-50\.0\.0-json-full\.zip}, out)
end

finish!
