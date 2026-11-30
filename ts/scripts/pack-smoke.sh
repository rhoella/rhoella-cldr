#!/bin/sh
# Pack-and-smoke CI gate: npm pack (which builds via prepack), install
# the tarball in a scratch dir, and run a plain require() and a plain
# import() of the entry point — both against the INSTALLED package, so
# the data/ discovery anchors and the manifest seals are exercised
# exactly as a consumer sees them. Packaging regressions must fail
# here, before any publish.
set -eu
cd "$(dirname "$0")/../.."
# Build visibly (the finalize step's output belongs in the log), then
# pack with the prepack build skipped — the tarball is exactly what
# this tree just produced.
npm run build
tgz=$(npm pack --ignore-scripts --silent | tail -n 1)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
cp "$tgz" ts/scripts/smoke-cjs.cjs ts/scripts/smoke-esm.mjs "$scratch/"
cd "$scratch"
npm init --yes >/dev/null
npm install --no-audit --no-fund --silent "./$tgz"
echo "== plain require() (CJS) =="
node smoke-cjs.cjs
echo "== plain import() (ESM) =="
node smoke-esm.mjs
echo "pack smoke: OK"
