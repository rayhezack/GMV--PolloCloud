import type { ChainComparison, ChainFactor } from './chain-comparison';
import { count, rate } from './format.ts';

/** Keep source amounts and raw factors independent so reconciliation can detect a mismatch. */
export function chainAccounting(data: Pick<ChainComparison, 'total' | 'residual' | 'factors'>) {
  const product = (side: 'baseline' | 'current') =>
    data.factors.length && data.factors.every((f) => f[side] != null && Number.isFinite(f[side]))
      ? data.factors.reduce((n, f) => n * f[side]!, 1)
      : null;
  const baseline = data.total == null ? null : data.total.baseline - (data.residual?.baseline ?? 0);
  const current = data.total == null ? null : data.total.current - (data.residual?.current ?? 0);
  const delta = baseline == null || current == null ? null : current - baseline;
  const products = { baseline: product('baseline'), current: product('current') };
  const near = (a: number | null, b: number | null) =>
    a != null && b != null && Math.abs(a - b) <= 1e-8 * Math.max(1, Math.abs(a), Math.abs(b));
  return {
    baseline,
    current,
    delta,
    contribution: delta == null || !data.total?.delta ? null : delta / data.total.delta,
    product: products,
    matches: near(baseline, products.baseline) && near(current, products.current),
  };
}

/** AOV needs cents; a business-week daily mean can have fractional people. */
export function chainFactorValue(value: number | null, unit: ChainFactor['unit'], mode: 'day' | 'week') {
  if (value == null || !Number.isFinite(value)) return '—';
  if (unit === 'rate') return rate(value);
  if (unit === 'currency')
    return `${value < 0 ? '−' : ''}$${Math.abs(value).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
  return mode === 'day' ? count(value) : value.toLocaleString('en-US', { maximumFractionDigits: 1 });
}

/** The detail equation uses the numeric value, never a rounded percentage or currency. */
export const preciseFactorValue = (value: number | null) =>
  value == null || !Number.isFinite(value) ? '—' : String(value);
