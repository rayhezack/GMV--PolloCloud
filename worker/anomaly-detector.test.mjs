import test from 'node:test';
import assert from 'node:assert/strict';
import { assessDailyGmv, detectGmvAnomalies } from './anomaly-detector.ts';
const date = '2026-12-02';
const shift = (d, n) => new Date(Date.parse(d) + n * 86400000).toISOString().slice(0, 10);
const week = d => shift(d, -((new Date(d).getUTCDay() + 1) % 7));
function series(overrides = {}, level = () => 100) {
  return Array.from({ length: 210 }, (_, i) => {
    const period = shift(date, i - 209);
    return { period, week_start: week(period), value: overrides[period] ?? level(period) };
  });
}
const assess = data => assessDailyGmv(data, date, 'web');
test('Dec 2 high-base return is not an abnormal decline when WoW and same-weekday level are healthy', () => {
  const a = assess(series({ '2026-12-01': 141879.593, [date]: 111126.204, '2026-11-25': 96587.188 }, () => 101479));
  assert.equal(a.assessment.reason, 'high_base_return');
  assert.equal(a.assessment.status, 'base_effect');
  assert.ok(a.assessment.day.change < -.21);
  assert.ok(a.assessment.week.change > .15);
  assert.equal(a.alerts.length, 0);
});
test('confirmed down and up need matching weekly direction and a historical level deviation', () => {
  for (const [value, direction] of [[60, 'down'], [150, 'up']]) {
    const a = assess(series({ [date]: value }));
    assert.equal(a.assessment.status, 'anomaly');
    assert.ok(a.alerts.length > 0);
    assert.ok(a.alerts.every(s => s.direction === direction && s.validation.reason === 'confirmed'));
  }
});
test('low-base recovery and an isolated inflated prior-week comparison are not anomalies', () => {
  const rebound = assess(series({ '2026-12-01': 50, [date]: 100 }));
  assert.equal(rebound.assessment.reason, 'low_base_return');
  assert.deepEqual(rebound.alerts, []);
  const priorWeek = assess(series({ '2026-11-25': 200 }));
  assert.deepEqual(priorWeek.alerts, []);
  assert.equal(priorWeek.assessment.reason, 'baseline_conflict');
});
test('weekday seasonality is preserved rather than comparing Tuesday and Wednesday levels directly', () => {
  const a = assess(series({}, d => new Date(d).getUTCDay() === 2 ? 180 : 100));
  assert.deepEqual(a.alerts, []);
  assert.equal(a.assessment.status, 'normal');
});
test('persistent step-down remains anomalous against the prior week even if yesterday is already low', () => {
  const a = assess(series({ '2026-12-01': 60, [date]: 60 }));
  assert.equal(a.assessment.status, 'anomaly');
  assert.ok(a.alerts.some(s => s.window === 'week'));
  assert.ok(!a.alerts.some(s => s.window === 'day'));
});
test('missing comparison dates and insufficient history never become healthy zero-filled observations', () => {
  for (const missing of ['2026-12-01', '2026-11-25', date]) {
    const a = assess(series().filter(r => r.period !== missing));
    assert.equal(a.assessment.status, 'inconclusive');
    assert.equal(a.alerts.length, 0);
  }
  assert.equal(assess(series().slice(-50)).assessment.status, 'inconclusive');
});
test('observed zero GMV is a real loss, not a missing datum', () => {
  const a = assess(series({ [date]: 0 }));
  assert.equal(a.assessment.status, 'anomaly');
  assert.ok(a.alerts.every(s => s.change === -1));
});
test('thresholds use only preceding complete weeks and never learn from the target week or future', () => {
  const a = assess(series({ [date]: 60 }));
  const b = assess([...series({ [date]: 60, '2026-11-30': 1000000 }), { period:'2026-12-03',week_start:'2026-11-28',value:9999999 }]);
  assert.deepEqual(a.assessment.day.thresholds, b.assessment.day.thresholds);
  assert.deepEqual(a.assessment.week.thresholds, b.assessment.week.thresholds);
});
test('calendar markers are recalculated from current rules, independently per platform', () => {
  const rows = ['web','app','all'].flatMap(platform => series({
    '2026-12-01': platform === 'web' ? 180 : 100,
    [date]: platform === 'app' ? 50 : 100,
  }).map(r => ({ ...r, platform, gmv_usd:r.value })));
  const a = detectGmvAnomalies(rows, date, 'web');
  assert.ok(!a.anomalyDates.includes(date));
  assert.ok(a.anomalyDates.includes('2026-12-01'));
  assert.ok(a.alerts.every(s => s.platform === 'app'));
  assert.ok(detectGmvAnomalies(rows, date, 'app').anomalyDates.includes(date));
});
