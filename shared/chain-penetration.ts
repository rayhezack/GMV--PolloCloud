import type { ChainFactor } from './chain-comparison.ts';

export const PAYMENT_PENETRATION_KEY = 'paymentPenetration' as const;
export const PAYMENT_PENETRATION_CHILD_KEYS = [
  'subExposeRate',
  'subSubmitRate',
  'chainPaySuccessRate',
] as const;

export function paymentPenetrationFactor(
  factors: ChainFactor[],
  totalDelta?: number | null,
): ChainFactor | null {
  const children = PAYMENT_PENETRATION_CHILD_KEYS.map((key) => factors.find((f) => f.key === key));
  if (children.some((item) => !item)) return null;
  const resolved = children as ChainFactor[];
  const product = (side: 'baseline' | 'current') =>
    resolved.every((f) => f[side] != null && Number.isFinite(f[side]))
      ? resolved.reduce((acc, f) => acc * f[side]!, 1)
      : null;
  const effect = resolved.every((f) => f.effect != null && Number.isFinite(f.effect))
    ? resolved.reduce((acc, f) => acc + f.effect!, 0)
    : null;
  const contribution =
    effect != null && totalDelta != null
      ? totalDelta === 0
        ? null
        : effect / totalDelta
      : resolved.every((f) => f.contribution != null && Number.isFinite(f.contribution))
        ? resolved.reduce((acc, f) => acc + f.contribution!, 0)
        : null;
  return {
    key: PAYMENT_PENETRATION_KEY,
    label: '主动付费渗透率',
    unit: 'rate',
    baseline: product('baseline'),
    current: product('current'),
    effect,
    contribution,
  };
}
