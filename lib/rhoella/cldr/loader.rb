# frozen_string_literal: true

require "digest"
require "json"
require "net/http"
require "uri"

module Rhoella
  module Cldr
    # Raised for every way a remotely fetched sealed package can fail
    # to serve: a missing manifest, a manifest that fails its pin, an
    # artifact outside the manifest, a checksum or byte-size mismatch, a
    # transport failure. The message names the artifact — wrong locale
    # data must fail loudly, never silently serve.
    class DataError < StandardError; end

    # Rhoella::Cldr::Remote — the verified on-demand HTTP loader for a
    # sealed package served over HTTP (rhoella/rhoella-cldr#169).
    #
    # Fetches manifest.json (the seal) once, then only the artifacts a
    # call needs — every artifact is verified against the manifest's
    # sha256 and byte size BEFORE it is parsed or served, and a mismatch
    # raises DataError naming the artifact. Verified artifacts are cached
    # per loader instance (the seal is immutable). Lazy per locale:
    # calendar("en") fetches only calendars/en.json.
    #
    #   remote = Rhoella::Cldr::Remote.new("https://cdn.example/cldr/0.2.50")
    #   remote.calendar("en")        # => the parsed calendars/en.json
    #   remote.artifact_bytes("plural-rules.json") # => verified bytes
    #
    # base_url is the directory serving manifest.json and the artifacts
    # (a subset package written by tools/subset_package.rb, or the full
    # package on a static host). http: is an injectable callable
    # `->(url) { bytes }` (default: Net::HTTP GET); the manifest is the
    # trust root — pin it with manifest_sha256 when the URL is not
    # version-pinned.
    class Remote
      def initialize(base_url, http: nil, manifest_sha256: nil)
        @base_url = base_url.to_s.sub(%r{/+\z}, "")
        raise DataError, "remote: base_url must not be empty" if @base_url.empty?

        @http = http || method(:default_get)
        @manifest_sha256 = manifest_sha256
        @manifest = nil
        @bytes = {}
        @artifacts = {}
      end

      # The parsed manifest (the seal), fetched once.
      def manifest
        @manifest ||= begin
          raw = get("manifest.json")
          if @manifest_sha256
            actual = Digest::SHA256.hexdigest(raw)
            unless actual == @manifest_sha256
              raise DataError, "manifest checksum mismatch: expected #{@manifest_sha256}, got #{actual} — " \
                               "refusing to trust the fetched manifest"
            end
          end
          parsed = begin
            JSON.parse(raw.dup.force_encoding(Encoding::UTF_8))
          rescue JSON::ParserError => e
            raise DataError, "manifest.json is malformed JSON: #{e.message}"
          end
          unless parsed.is_a?(Hash) && parsed["artifacts"].is_a?(Hash) && parsed["locales"].is_a?(Array)
            raise DataError, "manifest.json carries no artifacts map/locales — not a sealed package manifest"
          end

          parsed
        end
      end

      # The locale set the remote package carries.
      def locales
        manifest.fetch("locales")
      end

      # Raw artifact bytes, fetched on demand and seal-verified before
      # being served.
      def artifact_bytes(name)
        @bytes[name] ||= begin
          entry = manifest["artifacts"][name]
          raise DataError, "artifact #{name.inspect} is not in the package manifest" unless entry

          raw = get(name)
          actual = Digest::SHA256.hexdigest(raw)
          if actual != entry["sha256"]
            raise DataError, "checksum mismatch for #{name.inspect}: expected #{entry['sha256']}, got #{actual} — " \
                             "the fetched artifact does not match the manifest seal; refusing to serve it"
          end
          if raw.bytesize != entry["bytes"]
            raise DataError, "byte size mismatch for #{name.inspect}: manifest #{entry['bytes']}, got #{raw.bytesize}"
          end

          raw
        end
      end

      # The parsed artifact for an exact manifest key, seal-verified
      # before parsing.
      def load_artifact(name)
        return @artifacts[name] if @artifacts.key?(name)

        raw = artifact_bytes(name)
        @artifacts[name] = begin
          JSON.parse(raw.dup.force_encoding(Encoding::UTF_8))
        rescue JSON::ParserError => e
          raise DataError, "artifact #{name.inspect} is malformed JSON: #{e.message}"
        end
      end

      # Fetch and verify every artifact in the seal; returns the count.
      def verify
        names = manifest.fetch("artifacts").keys
        names.each { |name| artifact_bytes(name) }
        names.size
      end

      # The calendar artifact for a locale (exact key), or nil when
      # absent (not fetched).
      def calendar(locale)
        fetch_exact("calendars/#{locale}.json")
      end

      # The RBNF artifact for a locale (exact key), or nil when absent
      # (not fetched).
      def rbnf(locale)
        fetch_exact("rbnf/#{locale}.json")
      end

      # The whole plural-rules artifact.
      def plural_rules
        load_artifact("plural-rules.json")
      end

      # The whole list-patterns artifact.
      def list_patterns
        load_artifact("list-patterns.json")
      end

      # The whole number-symbols artifact.
      def number_symbols
        load_artifact("number-symbols.json")
      end

      private

      def fetch_exact(name)
        return nil unless manifest["artifacts"].key?(name)

        load_artifact(name)
      end

      def get(name)
        url = "#{@base_url}/#{name}"
        raw = @http.call(url)
        raw = raw.to_s
        raw = raw.b unless raw.encoding == Encoding::BINARY
        raw
      rescue DataError
        raise
      rescue StandardError => e
        raise DataError, "failed to fetch #{url}: #{e.message}"
      end

      def default_get(url)
        response = Net::HTTP.get_response(URI.parse(url))
        unless response.is_a?(Net::HTTPSuccess)
          raise DataError, "failed to fetch #{url}: HTTP #{response.code} #{response.message}"
        end

        response.body.to_s
      end
    end
  end
end
