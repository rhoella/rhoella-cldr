# frozen_string_literal: true

# CLDR next-release upstream watch — report-only, never gates
# (rhoella/rhoella-cldr#178).
#
# Checks the CLDR upstream signals for the release after our pinned
# CLDR_RELEASE (tools/bake_cldr.rb — currently 49.1.0, so it watches
# for CLDR 50) and prints a markdown readiness report:
#
#   1. the CLDR release note page   cldr.unicode.org/downloads/cldr-<N>
#      (draft banner + release date; the 50 page is a draft with a
#      placeholder date until the release ships);
#   2. unicode-org/cldr             branch release-<N> and tag release-<N>;
#   3. unicode-org/cldr-json        GitHub releases (the source of the
#      cldr-<REL>-json-full.zip asset the bake downloads);
#   4. npm cldr-core                dist-tags + versions matching <N>.*;
#   5. unicode.org/Public/cldr/     whether the <N>/ directory carries
#      any archive yet;
#   6. our inventory                the pinned release, the bake tools,
#      the CLDR source families the bakes read, the artifact counts and
#      the UCD version of the sealed segmentation properties.
#
#   ruby tools/cldr_upstream_watch.rb                 # markdown report
#   ruby tools/cldr_upstream_watch.rb --json FILE     # also write JSON
#   ruby tools/cldr_upstream_watch.rb --strict        # exit 1 on a probe error
#
# Report-only: a probe failure is a row in the report, never a nonzero
# exit (only --strict turns probe errors into an exit 1, for local use).
# When a snapshot is detected the report points at
# docs/cldr50-checklist.md and the dry run:
#
#   CLDR_RELEASE=<REL> ruby tools/cldr_dry_run.rb
#
# Run weekly by .github/workflows/cldr-upstream-watch.yml.

require "json"
require "net/http"
require "time"
require "uri"

ROOT = File.expand_path("..", __dir__) unless defined?(ROOT)

module CldrWatch
  module_function

  RELEASES_PAGE = "https://cldr.unicode.org/downloads/cldr-%<major>s"
  PUBLIC_CLDR = "https://unicode.org/Public/cldr/"
  NPM_CORE = "https://registry.npmjs.org/cldr-core"
  API = "https://api.github.com"

  # The pin lives in ONE place: tools/bake_cldr.rb's CLDR_RELEASE default.
  def pin(text = File.read(File.join(ROOT, "tools", "bake_cldr.rb")))
    match = /CLDR_RELEASE\s*=\s*ENV\.fetch\(\s*"CLDR_RELEASE",\s*"([^"]+)"\s*\)/.match(text)
    raise "no CLDR_RELEASE pin found in tools/bake_cldr.rb" unless match

    match[1]
  end

  # "49.1.0" -> "50": the release the watch looks for.
  def target_major(pin)
    (pin.split(".").first.to_i + 1).to_s
  end

  # Parses "49.1.0", "50.0.0-BETA1", "v50.0.0", "release-49-1" shapes.
  def parse_version(str)
    s = str.to_s.strip.sub(/\Av/, "")
    if (m = /\Arelease-(\d+)-(\d+)\z/.match(s))
      s = "#{m[1]}.#{m[2]}.0"
    end
    match = /\A(\d+)\.(\d+)(?:\.(\d+))?(?:[-.](.+))?\z/.match(s)
    return nil unless match

    {
      major: match[1].to_i,
      minor: match[2].to_i,
      patch: (match[3] || "0").to_i,
      pre: match[4],
    }
  end

  # A comparable key: numeric triple, then final (1) after any pre-release (0).
  def release_key(version)
    parsed = parse_version(version)
    return nil unless parsed

    [parsed[:major], parsed[:minor], parsed[:patch], parsed[:pre] ? 0 : 1, parsed[:pre].to_s]
  end

  def newer?(candidate, baseline)
    a = release_key(candidate)
    b = release_key(baseline)
    a && b ? (a <=> b) == 1 : false
  end

  # The CLDR 50 release-note page state: draft banner + date cell.
  def release_page_state(html)
    text = html.to_s
      .gsub(%r{<script.*?</script>|<style.*?</style>}m, " ")
      .gsub(/<[^>]+>/, " ")
      .gsub("&nbsp;", " ")
      .gsub(/&[a-z]+;/, " ")
      .gsub(/\s+/, " ")
    draft = text.match?(/has not yet been released/i) ||
            text.match?(/Release Note\s*[—–-]*\s*DRAFT/i) ||
            text.match?(/\bDRAFT\b/) && text.match?(/in development/i)
    date = text[/\b(\d{4}-\d{2}-(?:XX|\d{2}))\b/, 1] || text[/\b(\d{4}-\d{2}-\d{2})\b/, 1]
    placeholder = !date.nil? && date.include?("XX")
    { draft: draft, date: date, placeholder: placeholder }
  end

  # The CLDR source families the bake tools read (scanned from tools/bake_*.rb).
  FAMILY_RE = /\bcldr-(?:annotations-derived|annotations|bcp47|core|dates|localenames|misc|numbers|person-names|rbnf|segments|subdivisions|units)(?:-full)?\b/.freeze

  def source_families(tool_texts)
    tool_texts.flat_map { |text| text.scan(FAMILY_RE) }.uniq.sort
  end

  # Parses href="..." directory entries from an Apache/HTML index page.
  def index_hrefs(html)
    html.to_s.scan(/href="([^"]+)"/).flatten
      .reject { |href| href.start_with?("?", "/", "http", "#") }
  end

  def http_get(url, redirects: 4)
    uri = URI(url)
    request = Net::HTTP::Get.new(uri)
    request["User-Agent"] = "rhoella-cldr-watch"
    request["Accept"] = "application/json" if uri.host == "api.github.com"
    token = ENV["GITHUB_TOKEN"].to_s.empty? ? ENV["GH_TOKEN"].to_s : ENV["GITHUB_TOKEN"].to_s
    request["Authorization"] = "Bearer #{token}" if !token.empty? && uri.host == "api.github.com"
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https",
                                                      open_timeout: 15, read_timeout: 25) { |http| http.request(request) }
    if response.is_a?(Net::HTTPRedirection) && redirects.positive? && response["location"]
      return http_get(URI.join(url, response["location"]).to_s, redirects: redirects - 1)
    end

    { code: response.code.to_i, body: response.body.to_s }
  end

  # Only these probe states mean "a next-release snapshot exists"; a draft
  # page, an absent ref, an error or a plain info row never counts.
  SNAPSHOT_STATES = %w[released present prerelease].freeze

  # One probe: returns a signal hash carrying the snapshot flag; never raises.
  def probe(signal_id, name, snapshot: false)
    result = yield
    result.merge(id: signal_id, name: name,
                 snapshot: snapshot && SNAPSHOT_STATES.include?(result[:state]))
  rescue StandardError => e
    { id: signal_id, name: name, state: "error", detail: "#{e.class}: #{e.message}", snapshot: false }
  end

  def github_json(path)
    res = http_get("#{API}#{path}")
    [res[:code], res[:code] == 200 ? JSON.parse(res[:body]) : nil]
  end

  # A GitHub ref probe: 200 = present, 404 = absent, anything else = error
  # (a rate-limited 403 must never read as "absent" or as a snapshot).
  def github_ref_state(code, label)
    case code
    when 200 then { state: "present", detail: "#{label} exists" }
    when 404 then { state: "absent", detail: "#{label}: HTTP 404" }
    else { state: "error", detail: "HTTP #{code} (GitHub API error — not a release signal)" }
    end
  end

  def collect(pinned:, now: Time.now.utc)
    major = target_major(pinned)
    manifest = JSON.parse(File.read(File.join(ROOT, "data", "manifest.json")))
    tools = Dir.glob(File.join(ROOT, "tools", "bake_*.rb")).sort
    reserved = %w[bake_cldr.rb bake_delta.rb bake_crate_payload.rb bake_all.rb]
    bake_tools = tools.map { |path| File.basename(path) } - reserved
    families = source_families(tools.map { |path| File.read(path) })
    unicode_version = begin
      props = JSON.parse(File.read(File.join(ROOT, "data", "unicode-properties.json")))
      props["unicode_version"] || props["ucd_version"]
    rescue StandardError
      nil
    end

    signals = []

    # 1. the release note page
    signals << probe("release_page", "CLDR #{major} release note page", snapshot: true) do
      url = format(RELEASES_PAGE, major: major)
      res = http_get(url)
      if res[:code] != 200
        { state: "absent", detail: "#{url}: HTTP #{res[:code]}" }
      else
        page = release_page_state(res[:body])
        state = page[:draft] ? "draft" : "released"
        date = page[:date] ? (page[:placeholder] ? "date placeholder #{page[:date]}" : "date #{page[:date]}") : "no date found"
        { state: state, detail: "#{url}: #{page[:draft] ? 'not yet released' : 'released'} (#{date})" }
      end
    end

    # 2. unicode-org/cldr branch + tag
    signals << probe("cldr_branch", "unicode-org/cldr branch release-#{major}", snapshot: true) do
      code, = github_json("/repos/unicode-org/cldr/branches/release-#{major}")
      github_ref_state(code, "branch release-#{major}")
    end
    signals << probe("cldr_tag", "unicode-org/cldr tag release-#{major}", snapshot: true) do
      code, = github_json("/repos/unicode-org/cldr/git/ref/tags/release-#{major}")
      github_ref_state(code, "tag release-#{major}")
    end

    # 3. latest releases of cldr and cldr-json
    signals << probe("cldr_latest", "unicode-org/cldr latest release") do
      code, data = github_json("/repos/unicode-org/cldr/releases/latest")
      if code == 200
        tag = data["tag_name"].to_s
        { state: newer?(tag, pinned) ? "newer" : "current",
          detail: "#{tag} (#{data['published_at']})" }
      else
        { state: "error", detail: "HTTP #{code}" }
      end
    end
    signals << probe("cldr_json_releases", "unicode-org/cldr-json releases", snapshot: true) do
      code, data = github_json("/repos/unicode-org/cldr-json/releases?per_page=30")
      if code == 200
        tags = data.map { |release| release["tag_name"].to_s }
        matching = tags.select { |tag| parse_version(tag) && parse_version(tag)[:major].to_s == major }
        latest = tags.first
        if matching.empty?
          { state: "absent", detail: "no #{major}.x release; latest #{latest}; #{tags.length} releases checked" }
        else
          { state: matching.any? { |tag| parse_version(tag)[:pre].nil? } ? "present" : "prerelease",
            detail: "#{major}.x releases: #{matching.join(', ')}" }
        end
      else
        { state: "error", detail: "HTTP #{code}" }
      end
    end

    # 4. npm cldr-core
    signals << probe("npm_cldr_core", "npm cldr-core", snapshot: true) do
      res = http_get(NPM_CORE)
      if res[:code] == 200
        data = JSON.parse(res[:body])
        dist_tags = data["dist-tags"] || {}
        versions = (data["versions"] || {}).keys
        matching = versions.select { |v| parse_version(v) && parse_version(v)[:major].to_s == major }
        latest = dist_tags["latest"].to_s
        detail = "latest #{latest}; dist-tags #{dist_tags.map { |k, v| "#{k} #{v}" }.join(', ')}"
        if matching.empty?
          { state: "absent", detail: "#{detail}; no #{major}.x versions" }
        else
          { state: matching.any? { |v| parse_version(v)[:pre].nil? } ? "present" : "prerelease",
            detail: "#{detail}; #{major}.x versions: #{matching.join(', ')}" }
        end
      else
        { state: "error", detail: "HTTP #{res[:code]}" }
      end
    end

    # 5. unicode.org/Public/cldr/<major>/
    signals << probe("public_cldr", "unicode.org/Public/cldr/#{major}/", snapshot: true) do
      res = http_get("#{PUBLIC_CLDR}#{major}/")
      if res[:code] != 200
        { state: "absent", detail: "HTTP #{res[:code]}" }
      else
        files = index_hrefs(res[:body]).reject { |href| href == "README.html" || href.end_with?("/") }
        archives = files.select { |href| href.match?(/\.(zip|tar\.gz)\z/) }
        if archives.empty?
          { state: "absent", detail: "directory present, no archives yet (#{files.length} entries)" }
        else
          { state: "present", detail: archives.join(", ") }
        end
      end
    end

    # 6. our own inventory (not a probe)
    signals << {
      id: "ucd_pin", name: "our UCD pin (unicode-properties.json)",
      state: "info", detail: "unicode_version #{unicode_version || 'unknown'}; update deliberately with the release",
      snapshot: false,
    }

    detected = signals.select { |signal| signal[:snapshot] }
    {
      checked_at: now.utc.iso8601,
      pinned_release: pinned,
      watching_for: major,
      inventory: {
        artifacts: manifest["artifacts"].length,
        baked: (manifest["baked"] || {}).length,
        locales: (manifest["locales"] || []).length,
        bake_tools: bake_tools.length,
        source_families: families,
        unicode_version: unicode_version,
      },
      signals: signals,
      snapshot_detected: !detected.empty?,
      detected_signals: detected.map { |signal| signal[:id] },
      verdict: verdict_for(major, pinned, detected),
    }
  end

  def verdict_for(major, pinned, detected)
    if detected.empty?
      "CLDR #{major} is not released yet — no snapshot detected (pinned CLDR #{pinned}). " \
        "Nothing gates; the next weekly run re-checks. When a snapshot appears: docs/cldr50-checklist.md, " \
        "then `CLDR_RELEASE=<REL> ruby tools/cldr_dry_run.rb`."
    else
      "CLDR #{major} snapshot detected (#{detected.map { |signal| signal[:name] }.join('; ')}). " \
        "Start docs/cldr50-checklist.md and run `CLDR_RELEASE=<REL> ruby tools/cldr_dry_run.rb` " \
        "— no committed bake changes until the release is confirmed."
    end
  end

  def render_markdown(report)
    inv = report[:inventory]
    lines = []
    lines << "## CLDR upstream watch (report-only, rhoella/rhoella-cldr#178)"
    lines << ""
    lines << "Pinned: CLDR **#{report[:pinned_release]}** (`tools/bake_cldr.rb`) · watching for **CLDR #{report[:watching_for]}** · checked #{report[:checked_at]}"
    lines << ""
    lines << "Inventory: #{inv[:artifacts]} artifacts, #{inv[:baked]} baked binaries, #{inv[:locales]} locales, " \
             "#{inv[:bake_tools]} bake tools, UCD #{inv[:unicode_version] || 'unknown'}."
    lines << ""
    lines << "Bake source families: #{inv[:source_families].join(', ')}"
    lines << ""
    lines << "| signal | state | detail |"
    lines << "|---|---|---|"
    report[:signals].each do |signal|
      detail = signal[:detail].to_s.gsub("|", "\\|")
      lines << "| #{signal[:name]} | #{signal[:state]} | #{detail} |"
    end
    lines << ""
    lines << "**Verdict**: #{report[:verdict]}"
    lines << ""
    lines << "_Report-only: probe failures are rows above and never gate. " \
             "Checklist: docs/cldr50-checklist.md · dry run: `CLDR_RELEASE=<REL> ruby tools/cldr_dry_run.rb`._"
    lines.join("\n") + "\n"
  end
end

if $PROGRAM_NAME == __FILE__
  json_out = nil
  strict = false
  args = ARGV.dup
  until args.empty?
    case (arg = args.shift)
    when "--json" then json_out = args.shift or abort("--json needs a FILE")
    when "--strict" then strict = true
    when "--help", "-h"
      puts "usage: ruby tools/cldr_upstream_watch.rb [--json FILE] [--strict]"
      exit 0
    else
      abort("unknown argument #{arg.inspect} (usage: ruby tools/cldr_upstream_watch.rb [--json FILE] [--strict])")
    end
  end

  report = CldrWatch.collect(pinned: CldrWatch.pin)
  print CldrWatch.render_markdown(report)
  if json_out
    File.write(json_out, JSON.pretty_generate(report) + "\n")
  end
  if strict && report[:signals].any? { |signal| signal[:state] == "error" }
    exit 1
  end
end
