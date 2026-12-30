# frozen_string_literal: true

# The rhoella-cldr package gate: pure stdlib, no engine dependency.
#
#   ruby tools/verify_cldr.rb    # what CI runs — three checks:
#
#   1. THE SEAL — every manifest artifact's sha256 and byte size match
#      the file on disk.
#   2. THE INVENTORY — the disk matches the manifest exactly (no
#      unmanifested files, none missing), every baked locale carries its
#      calendar and rbnf artifact, and the locale list agrees with the
#      per-artifact sets.
#   3. THE SCHEMA — every sealed artifact structurally validates against
#      its family's JSON Schema in schemas/ (tools/schema_check.rb).
#
# Engine-mediated verification (the checksum-verifying loader in rhoella
# exercising every read) runs in rhoella's own suite and CI; the
# twitter_cldr equivalence oracle runs there too (tools/verify_cldr.rb
# in the rhoella monorepo — the engine is what drives the comparison,
# so the oracle belongs with the engine, not with the data).

require "digest"
require "json"

DATA_DIR = File.expand_path("../data", __dir__)
MANIFEST = JSON.parse(File.read(File.join(DATA_DIR, "manifest.json")))

failures = []

# 1. The seal: every manifest entry matches its file.
MANIFEST["artifacts"].each do |path, entry|
  full = File.join(DATA_DIR, path)
  unless File.file?(full)
    failures << "manifest lists #{path.inspect}, but the file does not exist"
    next
  end
  actual = Digest::SHA256.file(full).hexdigest
  if actual != entry["sha256"]
    failures << "checksum mismatch for #{path.inspect}: manifest #{entry['sha256']}, " \
                "disk #{actual} — the sealed package was modified; re-run tools/bake_cldr.rb " \
                "or revert the artifact"
  end
  size = File.size(full)
  next if size == entry["bytes"]

  failures << "byte size mismatch for #{path.inspect}: manifest #{entry['bytes']}, disk #{size}"
end

# 2. The inventory: the disk matches the manifest exactly.
on_disk = Dir.glob("**/*.json", base: DATA_DIR).reject { |path| path == "manifest.json" }.sort
manifested = MANIFEST["artifacts"].keys.sort
(on_disk - manifested).each do |path|
  failures << "#{path.inspect} exists on disk but is not in the manifest (unsealed artifact)"
end
(manifested - on_disk).each do |path|
  failures << "#{path.inspect} is in the manifest but missing on disk"
end

# 2b. The baked binary artifacts (rhoella/rhoella#398): each entry in the
#     manifest's `baked` map seals a binary beside its JSON source —
#     sha256, byte size, the source artifact listed, and the format
#     magic/version at the head of the file.
require_relative "uca_root_bin"
require_relative "annotation_map_bin"
require_relative "json_tree_bin"
baked = MANIFEST["baked"] || {}
baked.each do |path, entry|
  full = File.join(DATA_DIR, path)
  unless File.file?(full)
    failures << "manifest seals baked #{path.inspect}, but the file does not exist"
    next
  end
  actual = Digest::SHA256.file(full).hexdigest
  if actual != entry["sha256"]
    failures << "baked checksum mismatch for #{path.inspect}: manifest #{entry['sha256']}, disk #{actual}"
  end
  size = File.size(full)
  if size != entry["bytes"]
    failures << "baked byte size mismatch for #{path.inspect}: manifest #{entry['bytes']}, disk #{size}"
  end
  unless MANIFEST["artifacts"].key?(entry["source"])
    failures << "baked #{path.inspect} names source #{entry['source'].inspect}, " \
                "which is not a sealed artifact"
  end
  formats = {
    UcaRootBin::FORMAT => [UcaRootBin::MAGIC, UcaRootBin::VERSION],
    AnnotationMapBin::FORMAT => [AnnotationMapBin::MAGIC, AnnotationMapBin::VERSION],
    JsonTreeBin::FORMAT => [JsonTreeBin::MAGIC, JsonTreeBin::VERSION],
  }
  magic, version = formats[entry["format"]]
  if magic.nil?
    failures << "baked #{path.inspect} has unknown format #{entry['format'].inspect}"
  else
    head = File.binread(full, 5).to_s
    unless head.bytesize >= 5 && head[0, 4] == magic && head.getbyte(4) == version
      failures << "baked #{path.inspect} does not start with #{magic.inspect}/v#{version}"
    end
  end
end
on_disk_bin = Dir.glob("**/*.bin", base: DATA_DIR).sort
(on_disk_bin - baked.keys.sort).each do |path|
  failures << "#{path.inspect} exists on disk but is not sealed under the manifest's baked map"
end
(baked.keys.sort - on_disk_bin).each do |path|
  failures << "baked #{path.inspect} is sealed but missing on disk"
end

# 3. Coherence: every baked locale carries its calendar artifact, and
#    the artifact sets agree with the locale list. rbnf is optional per
#    locale (CLDR 49 carries no RBNF for bo, eu, gl, nb, xh, zu — the
#    loader fails loudly there; the symbol/calendar surface still
#    serves).
MANIFEST["locales"].each do |locale|
  path = "calendars/#{locale}.json"
  next if MANIFEST["artifacts"].key?(path)

  failures << "locale #{locale.inspect} has no #{path.inspect} artifact"
end
rbnf_locales = MANIFEST["artifacts"].keys
                                .grep(%r{\Arbnf/(.+)\.json\z}) { Regexp.last_match(1) }.sort
missing_rbnf = (MANIFEST["locales"].sort - rbnf_locales)
failures << "rbnf/ artifacts do not cover #{missing_rbnf.inspect} (no CLDR RBNF data)" unless missing_rbnf.empty? || missing_rbnf == %w[bo eu gl nb xh zu]
locales = MANIFEST["artifacts"].keys.grep(%r{\Acalendars/(.+)\.json\z}) { Regexp.last_match(1) }.sort
next_locales = locales.sort
failures << "calendars/ artifacts cover #{next_locales.inspect}, manifest locales are " \
            "#{MANIFEST['locales'].sort}" unless next_locales == MANIFEST["locales"].sort

# 4. Coherence: the number-symbols artifact carries exactly the baked
#    locale set (the plurimath migration reads its symbols from here).
unless MANIFEST["artifacts"].key?("number-symbols.json")
  failures << "the manifest seals no \"number-symbols.json\" artifact"
end
if MANIFEST["artifacts"].key?("number-symbols.json")
  begin
    baked = JSON.parse(File.read(File.join(DATA_DIR, "number-symbols.json")))["locales"].keys.sort
    if baked != MANIFEST["locales"].sort
      failures << "number-symbols.json carries #{baked.inspect}, manifest locales are " \
                  "#{MANIFEST['locales'].sort}"
    end
  rescue JSON::ParserError => e
    failures << "number-symbols.json is malformed JSON: #{e.message}"
  end
end

# 5. Coherence: display-names artifacts cover exactly the baked locale
#    set (rhoella#39 — the display_name surface reads one per locale).
display_locales = MANIFEST["artifacts"].keys.grep(%r{\Adisplay-names/(.+)\.json\z}) { Regexp.last_match(1) }
                                    .reject { |key| key == "manifest" }.sort
unless display_locales == MANIFEST["locales"].sort
  failures << "display-names/ artifacts cover #{display_locales.inspect}, manifest locales are " \
              "#{MANIFEST['locales'].sort}"
end

# 6. Coherence: units artifacts cover exactly the baked locale set
#    (rhoella#40 — the unit_name/unit_pattern surface reads one per locale).
unit_locales = MANIFEST["artifacts"].keys.grep(%r{\Aunits/(.+)\.json\z}) { Regexp.last_match(1) }
                                .reject { |key| key == "manifest" }.sort
unless unit_locales == MANIFEST["locales"].sort
  failures << "units/ artifacts cover #{unit_locales.inspect}, manifest locales are " \
              "#{MANIFEST['locales'].sort}"
end

# 7. The schema (rhoella#265): every sealed artifact structurally
#    validates against its family's JSON Schema in schemas/ — the
#    machine-readable contract alongside the sha256 seals.
require_relative "schema_check"
failures.concat(SchemaCheck.run(DATA_DIR))

if failures.empty?
  schema_files = MANIFEST["artifacts"].keys.map { |path| SchemaCheck.schema_file_for(path) }.uniq
  warn "seal: #{MANIFEST['artifacts'].size} artifacts verify against the manifest " \
       "(CLDR #{MANIFEST['cldr_release']}; locales: #{MANIFEST['locales'].join(' ')})"
  warn "schema: #{MANIFEST['artifacts'].size} artifacts validate against " \
       "#{schema_files.size} family schemas (schemas/)"
else
  warn "verify FAILED — #{failures.size} problem(s):"
  failures.each { |failure| warn "  - #{failure}" }
  exit 1
end
