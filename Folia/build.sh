#!/usr/bin/env bash
set -euo pipefail

src="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$src/.." && pwd)"
out="$root/Source/FoliaPlayer"
export FOLIA_COMMIT=20381e2ad5faa65f5effd6419c918ab10c8d1761
node -e 'if (process.versions.node.split(".")[0] !== "24") throw Error("Folia requires Node 24")'
work="$(mktemp -d "${TMPDIR:-/tmp}/folia-ios.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
curl --fail --location --silent --show-error --retry 3 --connect-timeout 20 --max-time 240 \
  "https://codeload.github.com/chthollyphile/folia-major/tar.gz/$FOLIA_COMMIT" -o "$work/folia.tgz"
tar -xzf "$work/folia.tgz" -C "$work"
cd "$work/folia-major-$FOLIA_COMMIT"
cp "$src/bridge.tsx" "$src/index.html" "$src/ios.config.ts" .
rm -f public/folia-cover-sw.js public/icon.svg.bak
unset ELECTRON
npm ci --ignore-scripts --no-audit --no-fund --loglevel=error
if [[ "${FOLIA_TEST:-0}" == 1 ]]; then
  printf '%s\n' '{"extends":"./tsconfig.json","include":["./bridge.tsx","./src/**/*"]}' > tsconfig.bridge.json
  node_modules/.bin/tsc --noEmit -p tsconfig.bridge.json
fi
node_modules/.bin/vite build --config ios.config.ts --logLevel warn
cp LICENSE dist/Folia-AGPL.txt

node --input-type=module <<'NODE'
import { readFileSync, statSync, readdirSync } from 'node:fs';
import { resolve, sep } from 'node:path';
import assert from 'node:assert/strict';
const html = readFileSync('dist/index.html', 'utf8');
const scripts = [...html.matchAll(/<script\b[^>]*\bsrc=["']([^"']+)["']/gi)].map(found => found[1]);
const links = [...html.matchAll(/<link\b[^>]*\bhref=["']([^"']+)["']/gi)].map(found => found[1]);
assert(scripts.some(src => /^(?:\.\/)?assets\/.+\.js$/.test(src)), 'Missing Folia entry script');
for (const ref of [...scripts, ...links]) {
  const path = resolve('dist', ref.split(/[?#]/)[0]);
  assert(path.startsWith(resolve('dist') + sep), 'External Folia asset: ' + ref);
  const file = statSync(path);
  assert(file.isFile() && file.size > 0, 'Empty Folia asset: ' + ref);
}
assert.deepEqual(readdirSync('dist').filter(name => name.endsWith('.html')), ['index.html']);
NODE

mkdir -p "$root/Source"
rm -rf "$out"
mv dist "$out"
if [[ "${FOLIA_TEST:-0}" == 1 ]]; then
  cp "$src/smoke.mjs" .
  node smoke.mjs "$out"
fi
