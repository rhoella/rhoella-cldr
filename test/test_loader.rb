# frozen_string_literal: true

# The verified on-demand HTTP loader tests (Rhoella::Cldr::Remote,
# rhoella/rhoella-cldr#169): an injected http callable serves the real
# data/ tree with no network — laziness (only the manifest and the
# requested artifact are fetched), tamper rejection (a byte flipped in
# transit -> DataError, never parsed, served or cached), unknown
# artifacts and locales, transport failures, the manifest pin, a subset
# package manifest — and one end-to-end pass through the default
# Net::HTTP fetch over a loopback TCP server.
#
#   ruby -Ilib test/test_loader.rb

require_relative "test_helper"
require "digest"
require "fileutils"
require "json"
require "socket"
require "tmpdir"
require "uri"

REPO = TestHelper::REPO_ROOT
DATA = File.join(REPO, "data")
BASE = "https://cldr.example/v0.2.50"
MANIFEST_BYTES = File.binread(File.join(DATA, "manifest.json"))
SEAL = JSON.parse(MANIFEST_BYTES.dup.force_encoding(Encoding::UTF_8))

$LOAD_PATH.unshift(File.join(REPO, "lib"))
require "rhoella/cldr/loader"

def local_http(requests, dir: DATA, base: BASE, overrides: {}, fail: {})
  lambda do |url|
    requests << url
    prefix = "#{base}/"
    raise Rhoella::Cldr::DataError, "failed to fetch #{url}: HTTP 404 Not Found" unless url.start_with?(prefix)

    name = URI.decode_www_form_component(url.delete_prefix(prefix))
    raise "failed to fetch #{url}: #{fail[name]}" if fail[name]

    return overrides[name] if overrides[name]

    path = File.join(dir, *name.split("/"))
    raise Rhoella::Cldr::DataError, "failed to fetch #{url}: HTTP 404 Not Found" unless File.file?(path)

    File.binread(path)
  end
end

def tampered(bytes, offset = 20)
  copy = bytes.dup
  copy.setbyte(offset, copy.getbyte(offset) ^ 0x01)
  copy
end

def raises_data_error(pattern)
  yield
  raise "expected Rhoella::Cldr::DataError matching #{pattern.inspect}, but nothing was raised"
rescue Rhoella::Cldr::DataError => e
  raise "expected #{pattern.inspect} to match #{e.message.inspect}" unless pattern.match?(e.message)

  e
end

# A minimal static HTTP/1.1 server over TCPServer (stdlib only) for the
# default Net::HTTP path.
def with_http_server(dir)
  server = TCPServer.new("127.0.0.1", 0)
  port = server.addr[1]
  thread = Thread.new do
    loop do
      client = begin
        server.accept
      rescue IOError, Errno::EBADF, Errno::EINVAL
        break
      end
      begin
        request = client.gets
        next unless request

        while (line = client.gets) && line != "\r\n"; end
        path = request.split(" ")[1].to_s.split("?", 2).first
        name = URI.decode_www_form_component(path.to_s.sub(%r{\A/+}, ""))
        full = File.join(dir, *name.split("/"))
        if name.include?("..") || !File.file?(full)
          body = "not found"
          client.write("HTTP/1.1 404 Not Found\r\nContent-Type: text/plain\r\n" \
                       "Content-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n#{body}")
        else
          body = File.binread(full)
          client.write("HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\n" \
                       "Content-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n")
          client.write(body)
        end
      ensure
        client.close
      end
    end
  end
  yield "http://127.0.0.1:#{port}"
ensure
  server&.close
  thread&.join(2)
end

def without_proxy_env
  keys = %w[http_proxy HTTP_PROXY https_proxy HTTPS_PROXY all_proxy ALL_PROXY]
  saved = keys.to_h { |key| [key, ENV[key]] }
  keys.each { |key| ENV.delete(key) }
  yield
ensure
  saved.each { |key, value| value.nil? ? ENV.delete(key) : ENV[key] = value }
end

root = Dir.mktmpdir("rhoella-cldr-loader-test-")

begin
  check("remote is lazy: only the manifest and the requested artifact are fetched") do
    requests = []
    remote = Rhoella::Cldr::Remote.new(BASE, http: local_http(requests))
    assert_equal [], requests, "constructing the loader must not fetch anything"

    en = remote.calendar("en")
    assert_equal "January", en.dig("gregorian", "months", "format", "wide", "1")
    assert_equal ["#{BASE}/manifest.json", "#{BASE}/calendars/en.json"], requests

    # Verified artifacts are cached; an absent locale is nil without a request.
    remote.calendar("en")
    assert_equal nil, remote.calendar("xx")
    assert_equal ["#{BASE}/manifest.json", "#{BASE}/calendars/en.json"], requests

    # Each exact-key accessor fetches only its own artifact.
    assert_equal "SpelloutRules/spellout-cardinal", remote.rbnf("en").dig("roles", "cardinal")
    assert_equal "i = 1 and v = 0", remote.plural_rules.dig("cardinal", "en", "one")
    assert_equal "{0}, and {1}", remote.list_patterns.dig("locales", "en", "types", "standard", "end")
    assert_equal ".", remote.number_symbols.dig("locales", "en", "symbols", "decimal")
    assert_equal [
      "#{BASE}/manifest.json",
      "#{BASE}/calendars/en.json",
      "#{BASE}/rbnf/en.json",
      "#{BASE}/plural-rules.json",
      "#{BASE}/list-patterns.json",
      "#{BASE}/number-symbols.json",
    ], requests

    assert_equal "49.1.0", remote.manifest["cldr_release"]
    assert_equal 96, remote.locales.size
    assert_equal 6, requests.size, "manifest and locales reuse the fetched manifest"
  end

  check("a tampered artifact is rejected before parsing and never cached") do
    good = File.binread(File.join(DATA, "calendars", "en.json"))
    requests = []
    remote = Rhoella::Cldr::Remote.new(
      BASE, http: local_http(requests, overrides: { "calendars/en.json" => tampered(good) })
    )
    raises_data_error(/checksum mismatch for "calendars\/en\.json"/) { remote.calendar("en") }
    first = requests.count { |u| u.end_with?("/calendars/en.json") }
    raises_data_error(/checksum mismatch for "calendars\/en\.json"/) { remote.calendar("en") }
    second = requests.count { |u| u.end_with?("/calendars/en.json") }
    assert_equal first + 1, second, "a rejected artifact must be fetched again, never cached"

    # A byte-size mismatch (the sha256 matches, the declared size does not) refuses as loudly.
    entry = SEAL["artifacts"]["calendars/en.json"].merge("bytes" => 7)
    tainted = {
      "cldr_release" => SEAL["cldr_release"],
      "locales" => SEAL["locales"],
      "artifacts" => { "calendars/en.json" => entry },
    }
    manifest = JSON.generate(tainted)
    remote = Rhoella::Cldr::Remote.new(
      BASE, http: local_http([], overrides: { "manifest.json" => manifest })
    )
    raises_data_error(/byte size mismatch for "calendars\/en\.json": manifest 7/) { remote.calendar("en") }
  end

  check("the manifest pin is enforced before the manifest is trusted") do
    pinned = Rhoella::Cldr::Remote.new(
      BASE, http: local_http([]), manifest_sha256: Digest::SHA256.hexdigest(MANIFEST_BYTES)
    )
    assert_equal "en", pinned.calendar("en")["locale"]

    wrong = Rhoella::Cldr::Remote.new(BASE, http: local_http([]), manifest_sha256: "0" * 64)
    raises_data_error(/manifest checksum mismatch: expected 0{64}/) { wrong.locales }
  end

  check("unknown artifacts, transport failures and malformed manifests raise DataError") do
    requests = []
    remote = Rhoella::Cldr::Remote.new(BASE, http: local_http(requests))
    raises_data_error(/calendars\/xx\.json.*not in the package manifest/) { remote.load_artifact("calendars/xx.json") }
    assert_equal ["#{BASE}/manifest.json"], requests, "an unknown artifact is refused without fetching"

    # A raw transport exception from the injected http callable is wrapped.
    raising = Rhoella::Cldr::Remote.new(BASE, http: ->(_url) { raise IOError, "connection refused" })
    raises_data_error(%r{failed to fetch .*/manifest\.json: connection refused}) { raising.locales }

    missing = Rhoella::Cldr::Remote.new("https://cldr.example/nowhere", http: local_http([], base: BASE))
    raises_data_error(%r{failed to fetch .*: HTTP 404}) { missing.locales }

    malformed = Rhoella::Cldr::Remote.new(BASE, http: ->(_url) { "{not json" })
    raises_data_error(/manifest\.json is malformed JSON/) { malformed.locales }

    shapeless = Rhoella::Cldr::Remote.new(BASE, http: ->(_url) { "{}" })
    raises_data_error(/not a sealed package manifest/) { shapeless.locales }

    raises_data_error(/base_url must not be empty/) { Rhoella::Cldr::Remote.new("") }
  end

  check("a subset package manifest is served end to end") do
    scratch = File.join(root, "subset")
    artifacts = %w[plural-rules.json rbnf/en.json calendars/en.json]
    artifacts.each do |name|
      dest = File.join(scratch, *name.split("/"))
      FileUtils.mkdir_p(File.dirname(dest))
      FileUtils.cp(File.join(DATA, *name.split("/")), dest)
    end
    subset_manifest = {
      "cldr_release" => SEAL["cldr_release"],
      "locales" => ["en"],
      "artifacts" => artifacts.to_h { |name| [name, SEAL["artifacts"][name]] },
      "baked" => {},
    }
    File.write(File.join(scratch, "manifest.json"), JSON.pretty_generate(subset_manifest) << "\n")

    requests = []
    remote = Rhoella::Cldr::Remote.new(
      "https://subset.example/", http: local_http(requests, dir: scratch, base: "https://subset.example")
    )
    assert_equal ["en"], remote.locales
    assert_equal "en", remote.calendar("en")["locale"]
    assert_equal nil, remote.calendar("ja"), "a locale outside the subset is nil, not a fetch"
    assert_equal "i = 1 and v = 0", remote.plural_rules.dig("cardinal", "en", "one")
    remote.rbnf("en")
    assert_equal 3, remote.verify
    assert_equal [
      "https://subset.example/manifest.json",
      "https://subset.example/calendars/en.json",
      "https://subset.example/plural-rules.json",
      "https://subset.example/rbnf/en.json",
    ], requests
  end

  check("the default Net::HTTP fetch verifies over a loopback HTTP server") do
    without_proxy_env do
      with_http_server(DATA) do |url|
        remote = Rhoella::Cldr::Remote.new(url)
        assert_equal "January", remote.calendar("en").dig("gregorian", "months", "format", "wide", "1")
        assert_equal "i = 1 and v = 0", remote.plural_rules.dig("cardinal", "en", "one")
        assert_equal "49.1.0", remote.manifest["cldr_release"]
      end

      # An artifact the manifest seals but the server lacks is a loud HTTP failure.
      bare = File.join(root, "manifest-only")
      FileUtils.mkdir_p(bare)
      File.binwrite(File.join(bare, "manifest.json"), MANIFEST_BYTES)
      with_http_server(bare) do |url|
        remote = Rhoella::Cldr::Remote.new(url)
        raises_data_error(%r{failed to fetch .*/calendars/en\.json: HTTP 404}) { remote.calendar("en") }
      end
    end
  end

  check("the gem packages the loader and it loads without the engine") do
    require "rubygems"
    Dir.chdir(REPO) do
      spec = Gem::Specification.load(File.join(REPO, "rhoella-cldr.gemspec"))
      assert spec.files.include?("lib/rhoella/cldr/loader.rb"), "the gemspec does not pack lib/rhoella/cldr/loader.rb"
    end
    stdout, stderr, status = Open3.capture3(
      TestHelper::RUBY, "-I", File.join(REPO, "lib"), "-e",
      'require "rhoella/cldr/loader"; require "rhoella/cldr/data"; ' \
      'r = Rhoella::Cldr::Remote.new("https://x.example"); ' \
      'raise "wrong class" unless Rhoella::Cldr::DataError < StandardError; ' \
      'puts [Rhoella::Cldr::Data::PATH.end_with?("data"), r.class.name].join(" ")',
      chdir: REPO
    )
    assert status.success?, "loader subprocess failed: #{stderr}"
    assert_equal "true Rhoella::Cldr::Remote", stdout.strip
  end
ensure
  FileUtils.rm_rf(root)
end

finish!
