import { execFileSync } from 'node:child_process';
import path from 'node:path';
import { retainReleaseAssets, verifyReleaseAssets } from './retain-release-assets.mjs';

const index = process.argv.indexOf('--previous-dist');
if (index < 0 || !process.argv[index + 1]) {
  throw new Error(
    'Deployment requires --previous-dist /path/to/the/current-online-release/dist to preserve open tabs.',
  );
}
await retainReleaseAssets(path.resolve(process.argv[index + 1]), path.resolve('dist'));
console.log(
  `Verified ${await verifyReleaseAssets(path.resolve('dist'))} release assets, including the previous release.`,
);
execFileSync('pollocloud', ['deploy'], { stdio: 'inherit' });
