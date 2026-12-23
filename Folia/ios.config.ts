// Adapted from folia-major's vite.config.ts for the embedded iOS visualizer (AGPL-3.0).
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import react from '@vitejs/plugin-react';
import { defineConfig, type Plugin } from 'vite';
import { commandPinyinPlugin } from './dev/pinyin/commandPinyinPlugin.mjs';
import { traditionalLocalePlugin } from './dev/i18n/traditionalLocalePlugin.mjs';
import { webSourcePlugin } from './dev/sources/webSourcePlugin.mjs';
import { icuFoliaDataPlugin } from './dev/icuFolia/icuFoliaDataPlugin.mjs';
import { nebbiaStrokesPlugin } from './dev/nebbia/nebbiaStrokesPlugin.mjs';
import { lyricFallbackPlatformsPlugin, resolveLyricFallbackPlatforms } from './dev/build/lyricFallbackPlatforms.mjs';
import { LYRIC_FALLBACK_PLATFORMS } from './shared/lyricRelay.mjs';
import { BUILTIN_VISUALIZER_MODES } from './src/types/visualizerModes';

const platforms = resolveLyricFallbackPlatforms(process.env);
const commit = process.env.FOLIA_COMMIT!;
const expected = [
  'cadenza', 'cappella', 'claddagh', 'classic', 'diorama', 'fume', 'hanabi',
  'lumiere', 'machi', 'metaphor', 'monet', 'nebbia', 'partita', 'pendolo',
  'sonnet', 'still', 'tempera', 'tilt', 'tune',
];

function validateVisualizers(): Plugin {
  return {
    name: 'ios-visualizer-check',
    generateBundle(_, bundle) {
      const ids = Object.values(bundle).flatMap(chunk => chunk.type === 'chunk' ? chunk.moduleIds : []);
      const modes = ids.flatMap(id => {
        const match = id.match(/\/src\/components\/visualizer\/([^/]+)\/entry\.tsx$/);
        if (!match) return [];
        const mode = readFileSync(id, 'utf8').match(/^\s*mode:\s*'([^']+)'/m)?.[1];
        if (mode !== match[1]) throw new Error('Inconsistent Folia entry: ' + id);
        return [mode];
      });
      if (!ids.some(id => id.endsWith('/src/components/visualizer/registry.tsx')) ||
          modes.sort().join() !== expected.join() ||
          [...BUILTIN_VISUALIZER_MODES].sort().join() !== expected.join()) {
        this.error('Folia registry mismatch. Bundled modes: ' + modes.join(', '));
      }
      console.log('Verified all ' + modes.length + ' Folia visualizers in the iOS bundle.');
    },
  };
}

export default defineConfig({
  base: './',
  worker: { format: 'es' },
  plugins: [
    {
      name: 'ios-offline-fonts',
      enforce: 'pre',
      transform(css, id) {
        if (!id.endsWith('/src/index.css')) return;
        // WKWebView accepts bundled data only. Resolve the upstream CJK fallback locally.
        return css.replace(
          /url\('https:\/\/cdn\.jsdmirror\.cn\/npm\/@fontsource\/noto-serif-sc[^']+'\) format\('woff2'\)/g,
          "local('Songti SC'), local('Noto Serif SC')",
        );
      },
    },
    commandPinyinPlugin(),
    traditionalLocalePlugin(),
    webSourcePlugin(),
    icuFoliaDataPlugin(),
    nebbiaStrokesPlugin(),
    lyricFallbackPlatformsPlugin({ platforms }),
    react(),
    validateVisualizers(),
  ],
  resolve: {
    alias: {
      '@': resolve('src'),
      '@folia/folium-source-kit': resolve('packages/folium-source-kit/src/index.ts'),
      '@folia/lyric-fallback': resolve('packages/lyric-fallback/src/index.ts'),
    },
  },
  define: {
    __COMMIT_HASH__: JSON.stringify(commit.slice(0, 7)),
    __GIT_BRANCH__: JSON.stringify('ios'),
    __BUILD_REPO__: JSON.stringify(process.env.GITHUB_REPOSITORY || 'dundaryusa3-spec/mixer'),
    __BUILD_COMMIT__: JSON.stringify(commit),
    __BUILD_KIND__: JSON.stringify('unofficial'),
    __BUILD_HOST__: JSON.stringify(''),
    __APP_VERSION__: JSON.stringify(JSON.parse(readFileSync('package.json', 'utf8')).version),
    __APP_VERSION_LABEL__: JSON.stringify('Mixer'),
    __APP_RELEASE_CHANNEL__: JSON.stringify('ios'),
    __DOCKER_STACK_VERSION__: JSON.stringify(''),
    __LYRIC_FALLBACK_PLATFORMS__: JSON.stringify(platforms),
    __LYRIC_FALLBACK_KNOWN_PLATFORMS__: JSON.stringify(LYRIC_FALLBACK_PLATFORMS),
  },
  build: {
    target: 'safari18',
    reportCompressedSize: false,
    rollupOptions: {
      input: 'index.html',
      output: {
        codeSplitting: {
          groups: [
            { name: 'three', test: /\/node_modules\/three\// },
            { name: 'lucide-icons', test: /\/node_modules\/lucide-react\/dist\/esm\/icons\//, minShareCount: 2 },
          ],
        },
      },
    },
  },
});
