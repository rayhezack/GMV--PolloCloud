import { readdir, readFile, mkdir, copyFile, writeFile } from 'node:fs/promises';
import { createHash } from 'node:crypto';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import { parseAst } from 'rollup/parseAst';

export async function assetInventory(dist) {
  const assets = {};
  async function visit(directory) {
    for (const item of await readdir(directory, { withFileTypes: true })) {
      const file = path.join(directory, item.name);
      if (item.isDirectory()) await visit(file);
      else
        assets[path.relative(dist, file).split(path.sep).join('/')] = createHash('sha256')
          .update(await readFile(file))
          .digest('hex');
    }
  }
  await visit(path.join(dist, 'assets'));
  return assets;
}

export async function retainReleaseAssets(previousDist, dist) {
  // Keep the entire graph, including shared React, CSS, fonts and diagrams.
  const previous = await assetInventory(previousDist);
  for (const [file, hash] of Object.entries(previous)) {
    const target = path.join(dist, file);
    const existing = await readFile(target).catch((error) => {
      if (error.code === 'ENOENT') return null;
      throw error;
    });
    if (existing) {
      if (createHash('sha256').update(existing).digest('hex') !== hash)
        throw new Error(`Immutable asset collision: ${file}`);
    } else {
      await mkdir(path.dirname(target), { recursive: true });
      await copyFile(path.join(previousDist, file), target);
    }
  }
  return Object.keys(previous).length;
}

export async function verifyReleaseAssets(dist) {
  const manifest = JSON.parse(await readFile(path.join(dist, '.vite/manifest.json'), 'utf8'));
  for (const [key, entry] of Object.entries(manifest)) {
    for (const file of [entry.file, ...(entry.css ?? []), ...(entry.assets ?? [])])
      await readFile(path.join(dist, file));
    for (const dependency of [...(entry.imports ?? []), ...(entry.dynamicImports ?? [])]) {
      if (!manifest[dependency]) throw new Error(`Missing module dependency: ${key} -> ${dependency}`);
    }
  }
  const inventory = await assetInventory(dist);
  // The current Vite manifest doesn't describe older graphs retained for open tabs.
  for (const file of Object.keys(inventory).filter((file) => file.endsWith('.js'))) {
    const nodes = [parseAst(await readFile(path.join(dist, file), 'utf8'))];
    while (nodes.length) {
      const node = nodes.pop();
      if (
        ['ImportDeclaration', 'ExportNamedDeclaration', 'ExportAllDeclaration', 'ImportExpression'].includes(node.type)
      ) {
        const source = node.source?.value;
        if (typeof source === 'string' && source.startsWith('.')) {
          const dependency = path.posix.normalize(path.posix.join(path.posix.dirname(file), source.split('?')[0]));
          if (!inventory[dependency]) throw new Error(`Missing retained module: ${file} -> ${source}`);
        }
      }
      for (const value of Object.values(node)) {
        if (Array.isArray(value)) nodes.push(...value.filter((child) => child?.type));
        else if (value?.type) nodes.push(value);
      }
    }
  }
  await writeFile(path.join(dist, 'asset-manifest.json'), JSON.stringify({ assets: inventory }) + '\n');
  return Object.keys(inventory).length;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const from = process.argv.indexOf('--from');
  if (from < 0 || !process.argv[from + 1])
    throw new Error('Usage: node scripts/retain-release-assets.mjs --from /path/to/previous/dist');
  const dist = path.resolve('dist');
  const count = await retainReleaseAssets(path.resolve(process.argv[from + 1]), dist);
  console.log(`Retained ${count} previous assets; verified ${await verifyReleaseAssets(dist)} total assets.`);
}
