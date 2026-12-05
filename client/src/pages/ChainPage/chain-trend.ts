import { getBusinessWeekStart } from '../../../../shared/business-week.ts';
import type { ChainTrendPoint } from '../../../../shared/chain-comparison.ts';
import { shiftDay, type TrendBucket } from '../../components/v62/trend-data.ts';

const CHAIN_RATIO_ATOMS: Record<string, readonly [string, string]> = {
  paymentPenetration: ['payUv', 'activeUv'],
  subExposeRate: ['exposeUv', 'activeUv'],
  subSubmitRate: ['submitUv', 'exposeUv'],
  chainPaySuccessRate: ['payUv', 'submitUv'],
  chainArppu: ['gmvUsd', 'payUv'],
  renewalRate: ['renewUserCnt', 'expireUserCnt'],
  renewalAov: ['renewAmountUsd', 'renewUserCnt'],
};

const isFiniteNum = (v: number | null | undefined): v is number => v != null && Number.isFinite(v);

/** Aggregate chain factor trends: daily values on day granularity; recomputed ratio-of-sums on week/month. */
export function chainTrendBuckets(
  rows: ChainTrendPoint[],
  factorKey: string,
  start: string,
  end: string,
  granularity: 'day' | 'week' | 'month',
): TrendBucket[] {
  const ratioSpec = CHAIN_RATIO_ATOMS[factorKey];
  const byDate = new Map(rows.map((row) => [row.date, row]));
  const hasObservation = (row: ChainTrendPoint | undefined): row is ChainTrendPoint => {
    if (!row) return false;
    if (ratioSpec && row.atoms) {
      const [numKey, denKey] = ratioSpec;
      return isFiniteNum(row.atoms[numKey]) && isFiniteNum(row.atoms[denKey]);
    }
    return isFiniteNum(row.values[factorKey]);
  };
  const aggregate = (items: ChainTrendPoint[]): number | null => {
    if (!items.length) return null;
    if (granularity === 'day') {
      const v = items[0].values[factorKey];
      return isFiniteNum(v) ? v : null;
    }
    if (
      ratioSpec &&
      items.every((item) => item.atoms && isFiniteNum(item.atoms[ratioSpec[0]]) && isFiniteNum(item.atoms[ratioSpec[1]]))
    ) {
      const [numKey, denKey] = ratioSpec;
      const num = items.reduce((s, item) => s + item.atoms![numKey]!, 0);
      const den = items.reduce((s, item) => s + item.atoms![denKey]!, 0);
      return den > 0 ? num / den : null;
    }
    const vals = items.map((item) => item.values[factorKey]);
    if (!vals.every(isFiniteNum)) return null;
    return vals.reduce((s, v) => s + v, 0) / vals.length;
  };

  const groups = new Map<string, ChainTrendPoint[]>();
  rows
    .filter((row) => row.date >= start && row.date <= end && hasObservation(row))
    .forEach((row) => {
      const key =
        granularity === 'week'
          ? getBusinessWeekStart(row.date)
          : granularity === 'month'
            ? row.date.slice(0, 7) + '-01'
            : row.date;
      groups.set(key, [...(groups.get(key) ?? []), row]);
    });
  if (granularity === 'day' && groups.size) {
    for (let d = start; d <= end; d = shiftDay(d, 1)) if (!groups.has(d)) groups.set(d, []);
  }
  return [...groups]
    .sort(([a], [b]) => a.localeCompare(b))
    .map(([date, items]) => {
      if (!items.length) return { date, selectedDate: date, dates: [date], value: NaN, baseline: null };
      const expected =
        granularity === 'week'
          ? 7
          : granularity === 'month'
            ? new Date(Number(date.slice(0, 4)), Number(date.slice(5, 7)), 0).getDate()
            : 1;
      const refItems = items.map((item) => byDate.get(shiftDay(item.date, -7)));
      const value = aggregate(items);
      const baseline = refItems.every(hasObservation) ? aggregate(refItems) : null;
      return {
        partial: items.length < expected ? `${items.length}/${expected} 天` : undefined,
        date,
        selectedDate: items.at(-1)!.date,
        dates: items.map((item) => item.date),
        value: value ?? NaN,
        baseline,
      };
    });
}
