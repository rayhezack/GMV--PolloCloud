/** Verify live chain atoms against the actual comparison calculator; read-only. */
import { readFileSync, writeFileSync } from 'node:fs';
import { buildChainComparison } from '../worker/chain-comparison.ts';
const path = process.argv[2];
if (!path)
  throw Error('Usage: node --experimental-strip-types scripts/verify-chain-accounting.mjs evidence-directory/');
const parts = JSON.parse(readFileSync(path + 'live-atoms.json'));
if (parts.some((p) => !p.success)) throw Error('capture failed');
const sources = { renewal: parts[0].results, active: parts[1].results };
const payment = parts[2].results;
const results = [];
for (const chainType of ['active', 'renewal'])
  for (const platform of chainType === 'renewal' ? ['web'] : ['all', 'web', 'app', 'ios', 'android'])
    for (const mode of ['week', 'day']) {
      const deviceType = ['ios', 'android'].includes(platform) ? platform : undefined;
      const scope = deviceType ? 'app' : platform;
      const source = sources[chainType].filter(
        (r) => (scope === 'all' || r.platform === scope) && (!deviceType || r.device_type === deviceType),
      );
      const pay = payment.filter(
        (r) =>
          r.pay_category === (chainType === 'active' ? 'ACTIVE_PAYMENT' : 'AUTO_RENEWAL') &&
          (scope === 'all' ||
            (scope === 'web' && r.device_type === 'web') ||
            (scope === 'app' && ['ios', 'android'].includes(r.device_type))) &&
          (!deviceType || r.device_type === deviceType),
      );
      const daily = [...new Set(pay.map((r) => r.period))].map((period) => ({
        period,
        gmv_usd: pay.filter((r) => r.period === period).reduce((n, r) => n + r.gmv_usd, 0),
      }));
      const params = {
        chainType,
        platform: scope,
        deviceType,
        mode,
        populationDimension: 'creation',
        baseline: mode === 'week' ? '2026-11-21' : '2026-11-25',
        analysis: mode === 'week' ? '2026-11-28' : '2026-12-02',
      };
      const d = buildChainComparison(params, source, daily);
      if (!d.ready) throw Error(JSON.stringify({ params, reason: d.reason }));
      const sides = {};
      for (const side of ['baseline', 'current']) {
        const product = d.factors.reduce((n, f) => n * f[side], 1);
        const sourceAmount =
          source
            .filter(
              (r) =>
                d.dates[side === 'current' ? 'analysis' : 'baseline'].includes(r.period) &&
                (chainType === 'active' || r.plan_tier === 'ALL'),
            )
            .reduce((n, r) => n + r[chainType === 'active' ? 'gmv_usd' : 'renew_amount_usd'], 0) /
          d.dates[side === 'current' ? 'analysis' : 'baseline'].length;
        const groupAmount = d.groups.reduce((n, g) => n + g[side], 0);
        if (Math.abs(sourceAmount - product) > 1e-7) throw Error('product mismatch');
        if (Math.abs(groupAmount - sourceAmount) > 0.001) throw Error('group mismatch');
        sides[side] = {
          product,
          sourceAmount,
          groupAmount,
          groupDifference: groupAmount - sourceAmount,
          factorValues: d.factors.map((f) => ({ key: f.key, value: f[side] })),
        };
      }
      const factorEffect = d.factors.reduce((n, f) => n + f.effect, 0),
        share = d.factors.reduce((n, f) => n + f.contribution, 0);
      if (d.total.delta !== 0 && Math.abs(share - 1) > 1e-10) throw Error('share mismatch');
      if (d.residual.contribution !== null) throw Error('coverage must not have contribution');
      for (const side of ['baseline', 'current'])
        if (Math.abs(d.total[side] - sides[side].sourceAmount) > 1e-7) throw Error('total not chain GMV');
      results.push({
        params,
        sides,
        chain: d.total,
        pay: d.paymentTotal,
        residual: d.residual,
        factorEffect,
        contributionSum: share,
      });
      if (platform === 'web' && mode === 'week') console.log(JSON.stringify(results.at(-1), null, 2));
    }
writeFileSync(path + 'verified.json', JSON.stringify({ passed: true, comparisons: results.length, results }, null, 2));
console.log('Verified comparisons:', results.length);
