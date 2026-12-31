# frozen_string_literal: true

# The subset-package tests (tools/subset_package.rb, rhoella/rhoella-cldr#169):
# determinism (same arguments -> byte-identical tree), the subset
# manifest's exact shape (verbatim seal entries, sorted, manifest-order
# locales), contents (only the chosen locales/families, the baked
# siblings, collation root, the de-u-co-phonebk variant), verification
# (tools/verify_cldr.rb passes on the subset; tampering breaks it), and
# the loud refusals (unknown locales/families, clobbering).
#
#   ruby test/test_subset_package.rb

require_relative "test_helper"
require "digest"
require "fileutils"
require "json"
require "tmpdir"

REPO = TestHelper::REPO_ROOT
DATA = File.join(REPO, "data")
SOURCE = JSON.parse(File.read(File.join(DATA, "manifest.json")))

def build_subset(root, name, *args)
  out = File.join(root, name)
  stdout, stderr, status = TestHelper.run_tool("subset_package.rb", "--out", out, *args)
  [out, stdout, stderr, status]
end

def files_under(dir)
  Dir.glob("**/*", base: dir).select { |path| File.file?(File.join(dir, path)) }.sort
end

def manifest_at(dir)
  JSON.parse(File.read(File.join(dir, "manifest.json")))
end

def copy_tree(from, to)
  FileUtils.mkdir_p(to)
  files_under(from).each do |path|
    dest = File.join(to, path)
    FileUtils.mkdir_p(File.dirname(dest))
    FileUtils.cp(File.join(from, path), dest)
  end
end

def flip_byte(path, offset = 20)
  bytes = File.binread(path)
  bytes.setbyte(offset, bytes.getbyte(offset) ^ 0x01)
  File.binwrite(path, bytes)
end

root = Dir.mktmpdir("rhoella-cldr-subset-test-")

begin
  # ---------------------------------------------------------------- list
  check("--list-families prints every family name, one per line, sorted") do
    stdout, _stderr, status = TestHelper.run_tool("subset_package.rb", "--list-families")
    assert status.success?, "subset_package.rb --list-families failed"
    families = stdout.lines.map(&:chomp)
    assert_equal families.sort, families, "families are not sorted"
    %w[annotations annotations-derived calendars collation currencies date-fields
       date-formats date-intervals delimiters display-names person-names rbnf
       time-zones units plural-rules number-symbols number-patterns subdivision-names
       week-data].each { |family| assert families.include?(family), "missing family #{family}" }
    assert !families.include?("delta"), "delta.json must not be a family"
    assert !families.include?("manifest"), "manifest.json must not be a family"
  end

  # ----------------------------------------------------------- determinism
  out_a = nil
  check("same arguments -> byte-identical subset (argument order is irrelevant)") do
    out_a, stdout, stderr, status = build_subset(
      root, "determinism-a",
      "--locales", "en,ja",
      "--families", "calendars,collation,plural-rules,annotations,number-symbols,rbnf"
    )
    assert status.success?, "build failed: #{stderr}"
    assert_match(/^subset: 12 artifacts/, stdout)
    out_b, _stdout, _stderr, status_b = build_subset(
      root, "determinism-b",
      "--locales", "ja,en",
      "--families", "rbnf,number-symbols,annotations,plural-rules,collation,calendars"
    )
    assert status_b.success?, "second build failed"
    assert_equal files_under(out_a), files_under(out_b), "trees differ in file set"
    files_under(out_a).each do |path|
      assert_equal Digest::SHA256.file(File.join(out_a, path)).hexdigest,
                   Digest::SHA256.file(File.join(out_b, path)).hexdigest,
                   "bytes differ for #{path}"
    end
  end

  check("the subset manifest is exactly {cldr_release, locales, artifacts, baked}, sorted, entries verbatim") do
    text = File.read(File.join(out_a, "manifest.json"))
    manifest = JSON.parse(text)
    assert_equal %w[cldr_release locales artifacts baked], manifest.keys, "manifest keys/order"
    assert_equal SOURCE["cldr_release"], manifest["cldr_release"]
    assert_equal %w[en ja], manifest["locales"], "locales must keep the source manifest order"
    assert_equal manifest["artifacts"].keys.sort, manifest["artifacts"].keys, "artifacts not sorted"
    assert_equal manifest["baked"].keys.sort, manifest["baked"].keys, "baked not sorted"
    manifest["artifacts"].each do |path, entry|
      assert_equal SOURCE["artifacts"][path], entry, "artifact seal not verbatim: #{path}"
    end
    manifest["baked"].each do |path, entry|
      assert_equal SOURCE["baked"][path], entry, "baked seal not verbatim: #{path}"
    end
    assert text.start_with?("{\n  \"cldr_release\": \""), "manifest must lead with cldr_release"
  end

  check("the subset carries only the chosen locales/families plus their baked siblings") do
    manifest = manifest_at(out_a)
    expected_artifacts = %w[
      annotations/en.json annotations/ja.json annotations/manifest.json
      calendars/en.json calendars/ja.json
      collation/ja.json collation/manifest.json collation/root.json
      number-symbols.json plural-rules.json
      rbnf/en.json rbnf/ja.json
    ]
    expected_baked = %w[
      annotations/en.bin annotations/ja.bin
      calendars/en.bin calendars/ja.bin
      collation/root.bin rbnf/en.bin rbnf/ja.bin
    ]
    assert_equal expected_artifacts, manifest["artifacts"].keys
    assert_equal expected_baked, manifest["baked"].keys
    assert_equal (expected_artifacts + expected_baked + ["manifest.json"]).sort, files_under(out_a)
    # The baked entries' sources are exactly the included JSON artifacts that have a baked form.
    manifest["baked"].each_value do |entry|
      assert manifest["artifacts"].key?(entry["source"]), "baked source #{entry['source']} not included"
    end
    %w[delta.json calendars/fr.json units/en.json annotations/de.bin units/en.bin].each do |path|
      assert !File.exist?(File.join(out_a, path)), "#{path} must not be in the subset"
    end
  end

  # ---------------------------------------------------------- verification
  check("the written subset passes tools/verify_cldr.rb") do
    _stdout, stderr, status = TestHelper.run_tool("verify_cldr.rb", out_a)
    assert status.success?, "verify_cldr.rb failed on the subset: #{stderr}"
    assert_match(/seal: 12 artifacts verify/, stderr)
    assert_match(/schema: 12 artifacts validate against 8 family schemas/, stderr)
  end

  check("a tampered artifact or baked binary breaks subset verification") do
    scratch = File.join(root, "tamper-artifact")
    copy_tree(out_a, scratch)
    flip_byte(File.join(scratch, "calendars", "en.json"))
    _stdout, stderr, status = TestHelper.run_tool("verify_cldr.rb", scratch)
    assert !status.success?, "tampered artifact verified"
    assert_match(/checksum mismatch for "calendars\/en\.json"/, stderr)

    scratch = File.join(root, "tamper-baked")
    copy_tree(out_a, scratch)
    flip_byte(File.join(scratch, "calendars", "en.bin"))
    _stdout, stderr, status = TestHelper.run_tool("verify_cldr.rb", scratch)
    assert !status.success?, "tampered baked binary verified"
    assert_match(/baked checksum mismatch for "calendars\/en\.bin"/, stderr)

    scratch = File.join(root, "tamper-extra")
    copy_tree(out_a, scratch)
    File.write(File.join(scratch, "units-extra.json"), "{}\n")
    _stdout, stderr, status = TestHelper.run_tool("verify_cldr.rb", scratch)
    assert !status.success?, "an unsealed extra file verified"
    assert_match(/units-extra\.json.* not in the manifest/, stderr)
  end

  # ------------------------------------------------------- selection rules
  check("collation: root.json is locale-independent; de-u-co-phonebk rides with de") do
    out_de, _stdout, stderr, status = build_subset(root, "collation-de", "--locales", "de", "--families", "collation")
    assert status.success?, "de collation subset failed: #{stderr}"
    manifest = manifest_at(out_de)
    assert_equal ["collation/de-u-co-phonebk.json", "collation/manifest.json", "collation/root.json"],
                 manifest["artifacts"].keys
    assert_equal ["collation/root.bin"], manifest["baked"].keys
    assert_equal %w[de], manifest["locales"]

    out_ja, _stdout, stderr, status = build_subset(root, "collation-ja", "--locales", "ja", "--families", "collation")
    assert status.success?, "ja collation subset failed: #{stderr}"
    manifest = manifest_at(out_ja)
    assert_equal ["collation/ja.json", "collation/manifest.json", "collation/root.json"],
                 manifest["artifacts"].keys
    assert_equal ["collation/root.bin"], manifest["baked"].keys
  end

  check("a subset without the whole-package families still verifies") do
    out_root, stdout, stderr, status = build_subset(
      root, "singletons-only", "--locales", "en", "--families", "plural-rules,number-symbols"
    )
    assert status.success?, "singletons-only subset failed: #{stderr}"
    manifest = manifest_at(out_root)
    assert_equal %w[number-symbols.json plural-rules.json], manifest["artifacts"].keys
    assert_equal({}, manifest["baked"])
    assert_match(/^subset: 2 artifacts \(43923 bytes\) \+ 0 baked/, stdout)

    # bo has no CLDR RBNF data: a calendars+rbnf subset for bo,en verifies
    # with rbnf/bo.json absent, and bo is kept before en only by manifest order.
    out_bo, _stdout, stderr, status = build_subset(
      root, "rbnf-absent-bo", "--locales", "bo,en", "--families", "calendars,rbnf"
    )
    assert status.success?, "bo,en subset failed: #{stderr}"
    manifest = manifest_at(out_bo)
    assert_equal %w[en bo], manifest["locales"], "manifest-order locales"
    assert_equal %w[calendars/bo.json calendars/en.json rbnf/en.json], manifest["artifacts"].keys
  end

  # ------------------------------------------------------------- refusals
  check("unknown locales and families are refused loudly, before writing anything") do
    out, _stdout, stderr, status = build_subset(root, "unknown-locale", "--locales", "en,xx")
    assert !status.success?, "unknown locale accepted"
    assert_match(/unknown locale\(s\): xx/, stderr)
    assert !File.exist?(out), "output directory written on a refused locale"

    out, _stdout, stderr, status = build_subset(
      root, "unknown-family", "--locales", "en", "--families", "plural-rules,bogus"
    )
    assert !status.success?, "unknown family accepted"
    assert_match(/unknown family\(ies\): bogus/, stderr)
    assert_match(/known families: annotations,/, stderr)
    assert !File.exist?(out), "output directory written on a refused family"

    _out, _stdout, stderr, status = build_subset(root, "empty-locales", "--locales", " , ")
    assert !status.success?, "an empty --locales accepted"
    assert_match(/--locales is empty/, stderr)
  end

  check("an existing non-empty output directory or the source package is never clobbered") do
    occupied = File.join(root, "occupied")
    FileUtils.mkdir_p(occupied)
    keep = File.join(occupied, "keep.txt")
    File.write(keep, "mine\n")
    _out, _stdout, stderr, status = build_subset(
      root, "occupied", "--locales", "en", "--families", "plural-rules"
    )
    assert !status.success?, "a non-empty --out was accepted"
    assert_match(/occupied is not empty/, stderr)
    assert_equal "mine\n", File.read(keep), "existing file touched"

    _stdout, stderr, status = TestHelper.run_tool(
      "subset_package.rb", "--out", DATA, "--locales", "en", "--families", "plural-rules"
    )
    assert !status.success?, "the source package directory was accepted as --out"
    assert_match(/must not be the source package directory/, stderr)

    inside = File.join(DATA, "subset-should-not-exist")
    _stdout, stderr, status = TestHelper.run_tool(
      "subset_package.rb", "--out", inside, "--locales", "en", "--families", "plural-rules"
    )
    assert !status.success?, "an --out inside the source package was accepted"
    assert_match(/inside the source package/, stderr)
    assert !File.exist?(inside), "output written inside the source package"
  end

  check("a source without manifest.json is refused") do
    empty = File.join(root, "not-a-package")
    FileUtils.mkdir_p(empty)
    _stdout, stderr, status = TestHelper.run_tool("subset_package.rb", "--src", empty, "--list-families")
    assert !status.success?, "a source without manifest.json was accepted"
    assert_match(/carries no manifest\.json/, stderr)
  end
ensure
  FileUtils.rm_rf(root)
end

finish!
