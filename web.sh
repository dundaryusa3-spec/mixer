#!/bin/bash
set -eu
mkdir -p site
if [ ! -d upstream ]; then
 unzip -q ace-step-ui.zip
 mv ace-step-ui-*/ upstream
fi
if [ ! -d upstream/node_modules ]; then (cd upstream && npm ci --no-audit --no-fund); fi
upstream/node_modules/.bin/esbuild upstream/index.tsx --bundle --format=iife --target=safari16 --minify --define:process.env.API_KEY='""' --outfile=site/ui.js
cp tailwind.js bridge.js site/
python3 - <<'PY'
import re
s=open('upstream/index.html').read()
s=re.sub(r'<script type="importmap">.*?</script>','',s,flags=re.S)
s=re.sub(r'@import url.*?;\s*\n','',s)
s=s.replace('https://cdn.tailwindcss.com','tailwind.js').replace('type="module" src="/index.tsx"','src="bridge.js"></script><script src="ui.js"')
s=s.replace('<head>',"""<head><meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'self' file: 'unsafe-inline' 'unsafe-eval'; style-src 'unsafe-inline'; img-src data: blob: file:; media-src file: blob: data:; connect-src file: blob:; font-src data:;">""")
open('site/index.html','w').write(s)
PY
