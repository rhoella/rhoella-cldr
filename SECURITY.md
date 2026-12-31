# Security policy

## Supported versions

The latest released version on all four registries (the `0.2.x` line)
receives security fixes. Older versions are not maintained; please
upgrade before reporting an issue.

## Reporting a vulnerability

Please report vulnerabilities **privately** through GitHub's private
vulnerability reporting:

1. Open <https://github.com/rhoella/rhoella-cldr/security/advisories/new>
   (or the repository's **Security** tab → **Report a vulnerability**).
2. Describe the issue: affected version(s), the affected surface (the
   sealed `data/` artifacts, the manifest / sha256 seal and
   `tools/verify_cldr.rb`, the offline or HTTP loaders in the Ruby /
   TypeScript / Python / Rust wrappers, or the release workflows), a
   minimal reproduction, and the impact you believe it has.

Do **not** open a public issue, discussion, or pull request for a
suspected vulnerability. We will acknowledge the report through the
advisory, coordinate a fix and a release, and credit the reporter in the
published advisory unless they prefer otherwise.

## Scope

In scope: seal verification bypasses (a tampered or substituted
artifact that is accepted as verified), path-traversal or integrity
bugs in the subset builder and the verified HTTP loaders, malformed-data
crashes in the wrappers' readers, and supply-chain issues in this
repository's release workflows.

Out of scope: inaccuracies in the upstream CLDR data itself (report
those to Unicode/CLDR), vulnerabilities in dependencies already fixed
upstream, and data packages installed from untrusted sources outside the
manifest sha256 verification.

## Trust signals

- Release artifacts are built in GitHub Actions with build provenance:
  `gh attestation verify <file> --repo rhoella/rhoella-cldr` (npm
  tarball, PyPI distributions, crates.io `.crate`).
- npm, PyPI and crates.io uploads use Trusted Publishing (OIDC), with no
  long-lived tokens; the gem publishes through the metanorma/ci
  reusable workflow on RubyGems trusted publishing.
- Every artifact is SHA-256 sealed in `manifest.json`; `tools/verify_cldr.rb`
  verifies the seal, the inventory and the JSON Schemas.
- The repository is scored by the OpenSSF Scorecard (see the badge on the
  README).
