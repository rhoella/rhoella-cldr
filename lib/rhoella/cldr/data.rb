# frozen_string_literal: true

module Rhoella
  module Cldr
    # rhoella-cldr — the OPTIONAL CLDR data package for the rhoella
    # fleet. Pure data: this file is the only code in the gem, and it
    # carries exactly one thing — where the sealed artifacts live. The
    # rhoella engine's loader resolves here when this gem is installed;
    # every read is lazy and checksum-verified against
    # data/manifest.json (the seal: sha256 per artifact + the pinned
    # unicode-org/cldr-json release).
    module Data
      # The sealed package directory: data/ in this gem (manifest.json,
      # plural-rules.json, list-patterns.json, calendars/, rbnf/).
      PATH = File.expand_path("../../../data", __dir__).freeze
    end
  end
end
