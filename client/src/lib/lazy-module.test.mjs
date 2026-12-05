import test, { after, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import { build } from 'esbuild';
import { unlinkSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';

const output = fileURLToPath(new URL(`.lazy-module-${process.pid}.mjs`, import.meta.url));
await build({
  entryPoints: [fileURLToPath(new URL('./lazy-module.ts', import.meta.url))],
  outfile: output,
  bundle: true,
  platform: 'node',
  format: 'esm',
  packages: 'external',
});
const { isChunkLoadError, loadModule, reloadAfterChunkError } = await import(pathToFileURL(output).href);
const originalNavigator = Object.getOwnPropertyDescriptor(globalThis, 'navigator');
after(() => {
  unlinkSync(output);
  delete globalThis.window;
  delete globalThis.sessionStorage;
  Object.defineProperty(globalThis, 'navigator', originalNavigator);
});
let reloads;
beforeEach(() => {
  const values = new Map();
  reloads = 0;
  globalThis.window = {
    location: {
      reload() {
        reloads++;
      },
    },
  };
  globalThis.sessionStorage = {
    getItem: (key) => values.get(key) ?? null,
    setItem: (key, value) => values.set(key, value),
  };
  Object.defineProperty(globalThis, 'navigator', { configurable: true, value: { onLine: true } });
});
const chunkError = () => new TypeError('Failed to fetch dynamically imported module: /assets/old-reader.js');

for (const message of [
  'Failed to fetch dynamically imported module: /a.js',
  'Importing a module script failed.',
  'error loading dynamically imported module: /a.js',
  'Unable to preload CSS for /a.css',
  'Loading chunk 6 failed.',
  "The requested module '/src/components/v62/trend-data.ts' does not provide an export named 'chainTrendBuckets'",
]) {
  test(`recognizes browser module error: ${message}`, () => assert.ok(isChunkLoadError(new TypeError(message))));
}
test('a successful module is returned unchanged', async () => {
  const module = { default: () => null };
  assert.equal(await loadModule(async () => module), module);
  assert.equal(reloads, 0);
});
test('a transient module request recovers without reloading the page', async () => {
  let attempts = 0;
  assert.equal(
    await loadModule(async () => {
      if (++attempts === 1) throw chunkError();
      return 'reader';
    }),
    'reader',
  );
  assert.equal(attempts, 2);
  assert.equal(reloads, 0);
});
test('unavailable old modules trigger at most one refresh across all entry points', async () => {
  for (let index = 0; index < 3; index++)
    await assert.rejects(
      loadModule(async () => {
        throw chunkError();
      }),
    );
  assert.equal(reloads, 1);
});
test('ordinary rendering/import evaluation errors do not reload or retry', async () => {
  let attempts = 0;
  const error = new RangeError('Invalid time value');
  await assert.rejects(
    loadModule(async () => {
      attempts++;
      throw error;
    }),
    (caught) => caught === error,
  );
  assert.equal(attempts, 1);
  assert.equal(reloads, 0);
});
test('blocked storage leaves the error retryable without a reload loop', async () => {
  sessionStorage.getItem = () => {
    throw new Error('Storage blocked');
  };
  await assert.rejects(
    loadModule(async () => {
      throw chunkError();
    }),
    /dynamically imported module/,
  );
  assert.equal(reloads, 0);
});
test('offline users are not automatically reloaded', () => {
  navigator.onLine = false;
  assert.equal(reloadAfterChunkError(chunkError()), false);
  assert.equal(reloads, 0);
});
