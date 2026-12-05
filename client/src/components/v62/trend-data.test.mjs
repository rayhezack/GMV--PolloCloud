import test from 'node:test';
import assert from 'node:assert/strict';
import { revenueBuckets, cashFlowSeries } from './trend-data.ts';
import { chainTrendBuckets } from '../../pages/ChainPage/chain-trend.ts';
const row = (period, totalGmv) => ({ period, totalGmv });
test('daily comparison uses exactly seven days earlier, including zero revenue', () => {
  const result = revenueBuckets(
    [row('2026-10-01', 0), row('2026-10-08', 10), row('2026-10-09', 20)],
    'totalGmv',
    '2026-10-08',
    '2026-10-09',
    'day',
  );
  assert.equal(result[0].baseline, 0);
  assert.equal(result[1].baseline, null);
});
test('weekly aggregation uses business Saturdays and does not silently drop missing reference days', () => {
  const rows = [row('2026-10-02', 10), row('2026-10-09', 20), row('2026-10-10', 40)];
  const result = revenueBuckets(rows, 'totalGmv', '2026-10-09', '2026-10-10', 'week');
  assert.deepEqual(
    result.map((r) => r.date),
    ['2026-10-03', '2026-10-10'],
  );
  assert.equal(result[0].baseline, 10);
  assert.equal(result[1].baseline, null);
});

import { trendDomain, trendAxisLabel } from './trend-data.ts';
test('line domain reveals variation while containing both comparison series', () => {
  const values = [1500, 1800, 1720, 1660];
  const [low, high] = trendDomain(values);
  assert.ok(low > 1000 && low < Math.min(...values));
  assert.ok(high > Math.max(...values));
});
test('constant, missing and zero-only lines have finite, non-degenerate domains', () => {
  for (const values of [[1800, 1800], [0, 0], [null, NaN], []]) {
    const [low, high] = trendDomain(values);
    assert.ok(Number.isFinite(low) && Number.isFinite(high) && high > low);
  }
});
test('count ticks retain enough precision to avoid repeated 2k labels', () => {
  const ticks = [1000, 1250, 1500, 1750, 2000];
  const labels = ticks.map((value) => trendAxisLabel(value, 250, 'count'));
  assert.equal(new Set(labels).size, ticks.length);
  assert.equal(trendAxisLabel(1500, 250, 'count'), '1.5K');
});
test('rate ticks distinguish small changes in percentage points', () => {
  assert.notEqual(trendAxisLabel(0.452, 0.002, 'rate'), trendAxisLabel(0.454, 0.002, 'rate'));
});

test('Cash Flow comparisons retain exact date positions, missing references and real zero', () => {
  const result = cashFlowSeries(
    [null, 0, null, 120].map((baseline, index) => ({ date: `2026-10-${10 + index}`, value: 100 + index, baseline })),
  );
  assert.deepEqual(result.compare, [0, 120]);
  assert.deepEqual(result.compareIndices, [1, 3]);
  assert.deepEqual(
    result.data.map((point) => point.date),
    ['2026-10-10', '2026-10-11', '2026-10-12', '2026-10-13'],
  );
});

test('missing daily values make an explicit gap and never a zero', () => {
  const result = revenueBuckets(
    [row('2026-10-06', 10), row('2026-10-08', 20)],
    'totalGmv',
    '2026-10-06',
    '2026-10-08',
    'day',
  );
  assert.equal(result.length, 3);
  assert.equal(result[1].date, '2026-10-07');
  assert.ok(Number.isNaN(result[1].value));
  assert.equal(result[1].baseline, null);
});
test('incomplete weekly buckets declare actual coverage', () => {
  const result = revenueBuckets(
    [row('2026-10-10', 10), row('2026-10-11', 30)],
    'totalGmv',
    '2026-10-10',
    '2026-10-11',
    'week',
  );
  assert.equal(result[0].partial, '2/7 天');
  assert.equal(result[0].value, 20);
});

test('chainTrendBuckets recomputes multi-day penetration from summed pay_uv / active_uv instead of averaging daily rates', () => {
  // Day 1: 10/100 = 10%, Day 2: 90/900 = 10% -> equal, use asymmetric weights:
  // Day 1: 10/100 = 10%, Day 2: 10/900 = 1.111% -> arithmetic mean is 5.556%, true ratio-of-sums is 20/1000 = 2.0%!
  const trend = [
    { date: '2026-10-10', values: { paymentPenetration: 0.1, activeUv: 100 }, atoms: { payUv: 10, activeUv: 100 } },
    { date: '2026-10-11', values: { paymentPenetration: 10 / 900, activeUv: 900 }, atoms: { payUv: 10, activeUv: 900 } },
  ];
  const weekly = chainTrendBuckets(trend, 'paymentPenetration', '2026-10-10', '2026-10-11', 'week');
  assert.equal(weekly.length, 1);
  assert.ok(Math.abs(weekly[0].value - 0.02) < 1e-12, `expected 0.02, got ${weekly[0].value}`);
  assert.equal(weekly[0].partial, '2/7 天');
  // Daily preserves exact gap on missing day and never turns zero denominator into 0
  const daily = chainTrendBuckets(
    [
      { date: '2026-10-10', values: { paymentPenetration: 0.1 }, atoms: { payUv: 10, activeUv: 100 } },
      { date: '2026-10-12', values: { paymentPenetration: null }, atoms: { payUv: 0, activeUv: 0 } },
    ],
    'paymentPenetration',
    '2026-10-10',
    '2026-10-12',
    'day',
  );
  assert.equal(daily.length, 3);
  assert.equal(daily[0].value, 0.1);
  assert.ok(Number.isNaN(daily[1].value));
  assert.ok(Number.isNaN(daily[2].value));
});
