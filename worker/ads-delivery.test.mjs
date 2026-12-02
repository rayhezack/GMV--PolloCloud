import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { DatabaseSync } from 'node:sqlite';
import { adsCompleteDate, adsRefreshRanges } from '../shared/ads-source.ts';
import { buildAdsSql } from '../server/modules/maxcompute/ads-sql.ts';
import { ADS_COLUMNS, adsRowsByDate, publishAdsRows } from './ads-store.ts';

test('Shanghai T-2 and three-day ranges cover every D180 date once, with a 2026 floor', () => {
  assert.equal(adsCompleteDate(Date.parse('2026-12-02T00:00:00+08:00')), '2026-11-30');
  assert.equal(adsCompleteDate(Date.parse('2026-12-01T23:59:59+08:00')), '2026-11-29');
  const ranges = adsRefreshRanges('2026-12-02'),
    dates = [];
  assert.equal(ranges[0].end, '2026-11-30');
  for (const range of ranges) {
    assert.ok(Date.parse(range.end) - Date.parse(range.start) <= 2 * 86400000);
    for (let n = Date.parse(range.start); n <= Date.parse(range.end); n += 86400000)
      dates.push(new Date(n).toISOString().slice(0, 10));
  }
  assert.equal(ranges.length, 61);
  assert.equal(dates.length, 181);
  assert.equal(new Set(dates).size, 181);
  assert.equal(dates.sort().at(-1), '2026-11-30');
  assert.equal(adsRefreshRanges('2026-03-02').at(-1).start, '2026-01-01');
});

test('queries use delivery D0, aggregate extra dimensions, and reject incomplete/invalid dates', () => {
  const sql = buildAdsSql('2026-10-01', '2026-10-31', '2026-11-30');
  assert.match(sql, /FROM mc_prd\.ads_pollo_ad_attribution_delivery_daily_hip/);
  assert.match(sql, /reg_user_cnt_d0/);
  assert.match(sql, /p_date BETWEEN '20261001' AND '20261031'/);
  assert.match(sql, /UPPER\(ad_platform\) AS channel/);
  assert.doesNotMatch(sql, /cohort_user_cnt|product_type|is_first_purchase|match_level/);
  for (const dates of [
    ['2026-02-29'],
    ['2026-12-01', '2026-12-01', '2026-11-30'],
    ['2025-12-31'],
    ["2026-10-31';DELETE"],
  ])
    assert.throws(() => buildAdsSql(...dates));
});

function payload(overrides = {}) {
  const row = {
    period: '2026-10-31',
    week_start: '2026-10-31',
    week_end: '2026-11-06',
    channel: 'GOOGLE',
    country: 'US',
    platform: 'WEB',
    cost_usd: 12,
    impressions: 100,
    clicks: 10,
    register_user_cnt: 3,
    gmv_d0: 9,
    gmv_d14: null,
    gmv_d30: null,
    gmv_d60: null,
    gmv_d90: null,
    gmv_d180: null,
    source_row_count: 1,
    ...overrides,
  };
  return {
    column_names: [...ADS_COLUMNS, 'source_row_count'],
    rows: [[...ADS_COLUMNS, 'source_row_count'].map((c) => row[c])],
  };
}
function database() {
  const sqlite = new DatabaseSync(':memory:');
  sqlite.exec(readFileSync('db/0031_ads_delivery.sql', 'utf8'));
  let fail = false;
  const db = {
    prepare(sql) {
      return {
        sql,
        values: [],
        bind(...values) {
          this.values = values;
          return this;
        },
      };
    },
    async batch(statements) {
      sqlite.exec('BEGIN');
      try {
        for (const [i, s] of statements.entries()) {
          if (fail && i === 1) throw Error('injected write failure');
          sqlite.prepare(s.sql).run(...s.values);
        }
        sqlite.exec('COMMIT');
      } catch (error) {
        sqlite.exec('ROLLBACK');
        throw error;
      }
    },
  };
  return {
    sqlite,
    db,
    failNext: () => {
      fail = true;
    },
  };
}
test('delivery publishing is idempotent, preserves NULL windows, and rolls back a failed date', async () => {
  const { sqlite, db, failNext } = database();
  try {
    const rows = adsRowsByDate(payload(), '2026-10-31', '2026-10-31');
    await publishAdsRows(db, rows, 1);
    await publishAdsRows(db, rows, 2);
    assert.equal(sqlite.prepare('SELECT COUNT(*) n FROM pollo_da_ads_delivery_daily').get().n, 1);
    assert.equal(sqlite.prepare('SELECT gmv_d14 FROM pollo_da_ads_delivery_daily').get().gmv_d14, null);
    failNext();
    await assert.rejects(
      publishAdsRows(db, adsRowsByDate(payload({ cost_usd: 99 }), '2026-10-31', '2026-10-31')),
      /injected/,
    );
    assert.equal(sqlite.prepare('SELECT cost_usd FROM pollo_da_ads_delivery_daily').get().cost_usd, 12);
  } finally {
    sqlite.close();
  }
});
test('truncated, missing-day, duplicate-key and invalid-metric payloads cannot reach publication', () => {
  for (const value of [
    payload({ source_row_count: 2 }),
    payload({ cost_usd: -1 }),
    payload({ platform: 'all' }),
    payload({ gmv_d0: null }),
    payload({ week_start: '2026-10-30' }),
  ]) {
    assert.throws(() => adsRowsByDate(value, '2026-10-31', '2026-10-31'));
  }
  assert.throws(() => adsRowsByDate(payload(), '2026-10-30', '2026-10-31'), /缺失/);
  const duplicate = payload({ source_row_count: 2 });
  duplicate.rows.push(duplicate.rows[0]);
  assert.throws(() => adsRowsByDate(duplicate, '2026-10-31', '2026-10-31'), /维度/);
});
