# frozen_string_literal: true

require_relative "lib/rhoella/cldr/version"

Gem::Specification.new do |spec|
  spec.name = "rhoella-cldr"
  spec.version = Rhoella::Cldr::VERSION
  spec.authors = ["Metanorma"]
  spec.email = ["open.source@ribose.com"]
  spec.summary = "The sealed CLDR data package for the rhoella fleet"
  spec.description = "rhoella-cldr — the OPTIONAL CLDR locale data for the rhoella Fluent " \
    "engine: checksum-sealed JSON artifacts (plural rules, RBNF spellout/ordinal rule sets, " \
    "calendar symbol tables for the gregorian and sixteen non-gregorian CLDR calendars, " \
    "list patterns, per-locale number symbols) baked from " \
    "unicode-org/cldr-json at the release pinned in data/manifest.json. Pure data — no code " \
    "beyond the package PATH constant and the verified on-demand HTTP loader " \
    "(Rhoella::Cldr::Remote), no dependencies. Install it alongside rhoella when " \
    "the locale functions (SPELLOUT, ORDINAL, LIST, plural categories, calendar symbols, " \
    "number symbols) are needed; without it, rhoella's core Fluent resolution works and the " \
    "locale functions raise the named install-hint error."
  spec.homepage = "https://www.rhoella.org"
  spec.license = "BSD-2-Clause"

  spec.metadata = {
    "homepage_uri" => "https://www.rhoella.org",
    "source_code_uri" => "https://github.com/rhoella/rhoella-cldr",
    "changelog_uri" => "https://github.com/rhoella/rhoella-cldr/releases",
    "bug_tracker_uri" => "https://github.com/rhoella/rhoella-cldr/issues",
    "documentation_uri" => "https://www.rhoella.org",
    # Key-based pushes demand a one-time code; the OIDC trusted-publishing
    # releases are unaffected.
    "rubygems_mfa_required" => "true",
  }

  spec.required_ruby_version = ">= 3.0"
  spec.files = Dir["lib/**/*.rb", "data/**/*.json", "data/**/*.bin", "schemas/**/*.json", "docs/**/*.md", "README.md"]
  spec.require_paths = ["lib"]
end
