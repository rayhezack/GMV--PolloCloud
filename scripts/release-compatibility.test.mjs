import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, readFile, writeFile, readdir, rm, realpath, mkdir } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { build } from 'vite';
import { retainReleaseAssets, verifyReleaseAssets } from './retain-release-assets.mjs';

test('a new build keeps the complete module graph requested by an already open page', async () => {
  const root = await realpath(await mkdtemp(path.join(tmpdir(), 'pollo-release-')));
  try {
    await writeFile(path.join(root, 'index.html'), '<script type="module" src="/main.js"></script>');
    await writeFile(path.join(root, 'main.js'), 'window.openReport = () => import("./reader.js");');
    await writeFile(path.join(root, 'reader.js'), 'export default "previous report reader";');
    const options = {
      configFile: fileURLToPath(new URL('../vite.pollocloud.config.ts', import.meta.url)),
      root,
      logLevel: 'silent',
      build: { outDir: path.join(root, 'dist'), minify: false },
    };
    await build(options);
    const files = await readdir(path.join(root, 'dist/assets'));
    const previous = await Promise.all(
      files.map(async (file) => [file, await readFile(path.join(root, 'dist/assets', file))]),
    );
    await writeFile(path.join(root, 'reader.js'), 'export default "new report reader";');
    await build(options);
    for (const [file, bytes] of previous) {
      assert.ok(
        (await readFile(path.join(root, 'dist/assets', file)).catch(() => null))?.equals(bytes),
        `New deployment removed or changed the old module ${file}`,
      );
    }
  } finally {
    await rm(root, { recursive: true, force: true });
  }
});

test('a fresh release directory retains the full prior graph without changing its entry HTML', async () => {
  const root = await mkdtemp(path.join(tmpdir(), 'pollo-assets-'));
  try {
    const old = path.join(root, 'old'),
      current = path.join(root, 'new');
    await mkdir(path.join(old, 'assets'), { recursive: true });
    await mkdir(path.join(current, 'assets'), { recursive: true });
    await writeFile(path.join(old, 'assets/reader-old.js'), 'import "./react-old.js"');
    await writeFile(path.join(old, 'assets/react-old.js'), 'export const version = 19');
    await writeFile(path.join(old, 'assets/report-old.css'), 'article { color: red }');
    await writeFile(path.join(current, 'index.html'), 'current entry');
    assert.equal(await retainReleaseAssets(old, current), 3);
    assert.equal(await readFile(path.join(current, 'assets/reader-old.js'), 'utf8'), 'import "./react-old.js"');
    assert.equal(await readFile(path.join(current, 'assets/react-old.js'), 'utf8'), 'export const version = 19');
    assert.equal(await readFile(path.join(current, 'index.html'), 'utf8'), 'current entry');
    await writeFile(path.join(current, 'assets/reader-old.js'), 'different bytes');
    await assert.rejects(retainReleaseAssets(old, current), /Immutable asset collision/);
  } finally {
    await rm(root, { recursive: true, force: true });
  }
});

test('release verification rejects missing lazy dependencies and CSS before deployment', async () => {
  const root = await mkdtemp(path.join(tmpdir(), 'pollo-manifest-'));
  try {
    await mkdir(path.join(root, 'assets'));
    await mkdir(path.join(root, '.vite'));
    await writeFile(path.join(root, 'assets/index.js'), 'entry');
    const manifest = { 'index.html': { file: 'assets/index.js', dynamicImports: ['reader.tsx'] } };
    const save = () => writeFile(path.join(root, '.vite/manifest.json'), JSON.stringify(manifest));
    await save();
    await assert.rejects(verifyReleaseAssets(root), /Missing module dependency/);
    manifest['reader.tsx'] = { file: 'assets/reader.js', css: ['assets/reader.css'] };
    await writeFile(path.join(root, 'assets/reader.js'), 'reader');
    await save();
    await assert.rejects(verifyReleaseAssets(root), /ENOENT/);
    await writeFile(path.join(root, 'assets/reader.css'), 'article {}');
    assert.equal(await verifyReleaseAssets(root), 3);
    // Older graphs are no longer in the current Vite manifest, but must also work.
    await writeFile(path.join(root, 'assets/old-reader.js'), 'import "./missing-old-react.js";');
    await assert.rejects(verifyReleaseAssets(root), /Missing retained module/);
  } finally {
    await rm(root, { recursive: true, force: true });
  }
});
