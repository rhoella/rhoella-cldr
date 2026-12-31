# CLDR 50 readiness — upstream watch and dry-run checklist

The package pins **CLDR 49.1.0** (`tools/bake_cldr.rb`'s `CLDR_RELEASE`).
CLDR 50 is the next release; this page is the readiness checklist for
the day it ships (rhoella/rhoella-cldr#178). **No bake changes happen
until CLDR 50 is released** — the watch and the dry run are read-only.

## Status (checked 2027-01-01 by `ruby tools/cldr_upstream_watch.rb`)

| signal | state | detail |
|---|---|---|
| CLDR 50 release note page — <https://cldr.unicode.org/downloads/cldr-50> | draft | "This version is in development, and has not yet been released"; date cell placeholder `2026-03-XX` |
| unicode-org/cldr branch `release-50` | absent | HTTP 404 |
| unicode-org/cldr tag `release-50` | absent | HTTP 404 |
| unicode-org/cldr latest release | current | `release-49-1` (2026-12-23) |
| unicode-org/cldr-json releases | absent | latest `49.1.0`; no 50.x release |
| npm `cldr-core` dist-tags | absent | `latest` 49.1.0; `alpha` 49.0.0-ALPHA2, `beta` 49.0.0-BETA1; no 50.x versions |
| unicode.org/Public/cldr/50/ | absent | directory present, no archives yet |

The weekly **CLDR upstream watch** (`.github/workflows/cldr-upstream-watch.yml`,
Mondays 05:37 UTC, plus `workflow_dispatch`) runs
`ruby tools/cldr_upstream_watch.rb` and writes this table + a verdict to
the job summary (JSON report in the `cldr-upstream-watch` artifact). It
is **report-only**: probe errors are rows, never a failing job, and it
never touches the baked data.

Run it locally (the GitHub probes use `GITHUB_TOKEN` when set; without
one the unauthenticated API limit may show `error` rows):

```sh
ruby tools/cldr_upstream_watch.rb                  # markdown report
ruby tools/cldr_upstream_watch.rb --json report.json
GITHUB_TOKEN=... ruby tools/cldr_upstream_watch.rb --strict   # exit 1 on a probe error
```

What it watches, derived from the pin: the release major = pinned major
+ 1 (currently **50**), and the CLDR source families scanned from the
bake tools (currently: `cldr-core`, `cldr-dates-full`, `cldr-numbers-full`,
`cldr-misc-full`, `cldr-units-full`, `cldr-localenames-full`,
`cldr-annotations-full`, `cldr-annotations-derived-full`,
`cldr-person-names-full`, `cldr-subdivisions-full`, `cldr-segments-full`,
`cldr-rbnf`, `cldr-bcp47`, plus the XML-only common sources: segments,
transforms, supplemental/units, rgScope, and the Unicode property
tables). A **snapshot is detected** when any of these says the release
exists: the release note page is no longer a draft, the `release-<N>`
branch or tag exists, a `cldr-json` `<N>.x` release exists (final or
prerelease), npm `cldr-core` carries `<N>.x` versions, or
`unicode.org/Public/cldr/<N>/` carries an archive.

## The dry run — `tools/cldr_dry_run.rb`

A dry run bakes a candidate release in a **scratch git worktree** and
reports what would change, leaving the checkout untouched:

```sh
CLDR_RELEASE=50.0.0 ruby tools/cldr_dry_run.rb --plan            # steps + fetch URLs + cache preflight
CLDR_RELEASE=50.0.0 ruby tools/cldr_dry_run.rb                   # run, print the change summary
CLDR_RELEASE=50.0.0 ruby tools/cldr_dry_run.rb --out dry.json    # also write the JSON report
CLDR_RELEASE=50.0.0 ruby tools/cldr_dry_run.rb --keep --verbose  # keep the worktree and stream the log
```

It creates `git worktree add --detach <tmp>/worktree HEAD`, runs
`tools/bake_all.rb --no-check --report` there with `CLDR_RELEASE` and
the caches (`CLDR_CACHE`, `COLLATION_CACHE` — resolved like the bake
tools: env override → repo `.cldr-cache` → the user cache), then
reports:

* whether `bake_all` (every bake tool, `bake_delta` twice,
  `bake_crate_payload`, `verify_cldr.rb`) passed;
* the worktree's `git status` over `data/` + `rust/payload.tar.zst`
  (added / modified / removed artifact files);
* the `delta.json` summary (`from` → `to`: +added, -removed, ~changed,
  paths listed) and the re-baked payload size.

The worktree is removed afterwards (kept with `--keep` or when the bake
fails). The main checkout, the branches and the committed seal are never
modified. The offline caches are not on CI, so this is a local/owner
tool — the plan prints the exact URLs to fetch first and warns about
missing cache sources.

## Release-day checklist

1. **Confirm.** Run `ruby tools/cldr_upstream_watch.rb` (or read the
   weekly run): the release note page is released, `release-50` exists,
   `cldr-json` published `50.x`. Read the CLDR 50 release note's changes
   and Technical Preview marks (as for CLDR 49: see
   [`docs/cldr49-migration.md`](cldr49-migration.md)).
2. **Fetch the sources into the offline cache** (mirroring
   `.github/workflows/bake-repro.yml`; `--plan` prints the URLs for the
   release):
   * `cldr-<REL>-json-full.zip` — the unicode-org/cldr-json release
     asset (`releases/download/<REL>/cldr-<REL>-json-full.zip`), unzipped
     to `<CLDR_CACHE>/cldr-json-<REL>/`;
   * `cldr-common-<major.minor>.zip` — `unicode.org/Public/cldr/<major.minor>/`
     (extracted for collation; read as a zip by the XML-only bakes);
   * `rgScope-<REL>.xml` — `raw.githubusercontent.com/unicode-org/cldr/release-<major>/common/supplemental/rgScope.xml`;
   * the UCD property tables at the release's Unicode version — update the
     pins in `tools/bake_unicode_properties.rb` **deliberately** (they are
     sha256-pinned) and fetch into `<CLDR_CACHE>/ucd-<unicode>/`;
   * `allkeys.txt` and `UnicodeData.txt` at the release's UCA version into
     the collation cache (`tools/bake_collation.rb`'s `UCA_VERSION`).
3. **Dry run.** `CLDR_RELEASE=<REL> ruby tools/cldr_dry_run.rb --out cldr50-dry-run.json`.
   Inspect the delta: new artifact families, changed artifact shapes,
   removed files, payload size (the crate payload must stay ≤ 10 MiB
   zstd).
4. **Review the dry-run delta** before touching the committed tree:
   * new artifact families → a JSON Schema under `schemas/`, a
     `verify_cldr.rb` invariant, the subset-builder family list, the
     wrapper seal tests (ts/python/rust), the `bake_all.rb` driver picks
     the tool up automatically;
   * changed families → update the migration checklist
     (`docs/cldr50-migration.md`, following `docs/cldr49-migration.md`);
   * a new Unicode version → `unicode-properties.json` (property tables,
     `@missing` defaults — see `docs/unicode18-rules.md`) and, if UAX
     #29/#14 were revised, the segmentation rule overrides in
     `tools/bake_segmentation_rules.rb`;
   * transforms / unit conversion / collation: check the XML-only sources
     still parse and the override arrays are intact.
5. **Bump and re-bake deliberately.**
   * Update the `CLDR_RELEASE` default in every bake tool
     (`grep -l 'ENV.fetch("CLDR_RELEASE"' tools/*.rb`) and the constants
     that follow it (UCA/Unicode pins in `bake_collation.rb` /
     `bake_unicode_properties.rb`, `cldr_common_source.rb`);
   * Run `ruby tools/bake_all.rb` **with** the clean-diff gate (no
     `--no-check`): it bakes everything, re-verifies, and requires a
     clean `data/` + payload tree — commit the resulting diff;
   * Bump the package version first when the delta is computed?
     (CLDR 49 order: delta after the version bump, payload last —
     see the release notes in `CHANGELOG.md`);
   * `ruby tools/verify_cldr.rb`, the wrapper seal tests (they pin the
     CLDR release string), add `test/test_cldr50.rb` for the new data
     features, update the README artifact inventory + counts.
6. **Release.** Patch release (version bumps, delta, payload, PR, CI,
   the four registries, tag + GitHub Release object), then the legs'
   fixture sync (`rhoella`, `rhoella-rs`, `rhoella-ts`, `rhoella-py`).

## Not in scope

* No committed bake changes, no `CLDR_RELEASE` bump, no schema changes
  until CLDR 50 ships — the watch is report-only and the dry run works
  in a scratch worktree.
* The Survey Tool / CLDR upstream contributions are not part of this
  repo's workflow.
