import test from 'node:test';
import assert from 'node:assert/strict';
import { chainAccounting, chainFactorValue, preciseFactorValue } from './chain-accounting.ts';
const renewal = {
  comparison: { mode: 'week', chainType: 'renewal' },
  total: { baseline: 26172.524568448636, current: 30845.026391905376, delta: 4672.50182345674 },
  residual: {
    baseline: 3587.3472884486364,
    current: 3530.1233319053754,
    effect: -57.22395654326283,
    contribution: -0.012246962913099147,
  },
  factors: [
    { key: 'expireUserCnt', unit: 'count', baseline: 931, current: 1087.8, effect: 3872.1 },
    { key: 'renewalRate', unit: 'rate', baseline: 0.5331901181525242, current: 0.5024820739106454, effect: -1475.8 },
    {
      key: 'renewalAov',
      unit: 'currency',
      baseline: 45.4979397260274,
      current: 49.972380278082696,
      effect: 2333.42578,
    },
  ],
};
test('renewal exposes chain subtotal separately from payment and includes source gap in 100%', () => {
  const a = chainAccounting(renewal);
  assert.ok(Math.abs(a.current - 27314.90306) < 1e-8);
  assert.ok(Math.abs(a.product.current - a.current) < 1e-8);
  assert.ok(Math.abs(a.delta - 4729.72578) < 1e-8);
  assert.ok(Math.abs(a.contribution - 1.0122469629130991) < 1e-10);
  assert.ok(Math.abs(a.contribution + renewal.residual.contribution - 1) < 1e-10);
  assert.equal(a.matches, true);
});
test('factor presentation preserves fractional daily means and cents; exact details retain raw multiplier', () => {
  assert.equal(chainFactorValue(1087.8, 'count', 'week'), '1,087.8');
  assert.equal(chainFactorValue(1087.8, 'count', 'day'), '1,088');
  assert.equal(chainFactorValue(49.972380278082696, 'currency', 'week'), '$49.97');
  assert.equal(preciseFactorValue(0.5024820739106454), '0.5024820739106454');
  assert.equal(preciseFactorValue(null), '—');
});
test('active five factors restore the observed chain amount, with payment gap accounted separately', () => {
  const d = {
    comparison: { mode: 'week', chainType: 'active' },
    total: { baseline: 72040.33484346364, current: 86634.26446253035, delta: 14593.929619066697 },
    residual: { baseline: 1169.3421050166799, current: 1410.7852583978238, effect: 241.4431533811512 },
    factors: [
      [71403, 68056.2],
      [0.46655462655630714, 0.4503924697529395],
      [0.07657579232380964, 0.0806929401017878],
      [0.33531948255586047, 0.37664752971618015],
      [82.8512891494587, 91.48076342221181],
    ].map(([baseline, current]) => ({ baseline, current })),
  };
  const a = chainAccounting(d);
  assert.equal(a.matches, true);
  assert.ok(Math.abs(a.product.current - 85223.47920413253) < 1e-8);
  assert.ok(Math.abs(a.contribution + 241.4431533811512 / d.total.delta - 1) < 1e-10);
  assert.equal(
    chainAccounting({ ...d, factors: d.factors.map((f, i) => (i === 0 ? { ...f, current: 68056 } : f)) }).matches,
    false,
  );
});
test('zero net change never acquires a fabricated 100% and selected scopes can have no residual', () => {
  const data = {
    total: { baseline: 100, current: 100, delta: 0 },
    residual: null,
    factors: [
      { baseline: 10, current: 10 },
      { baseline: 10, current: 10 },
    ],
  };
  assert.equal(chainAccounting(data).contribution, null);
  assert.equal(chainAccounting(data).matches, true);
  assert.equal(chainAccounting({ ...data, factors: [{ baseline: null, current: 10 }] }).product.baseline, null);
});
