import type { GmvAnomalyAssessment } from '@shared/gmv-anomaly';
import { anomalyAssessmentText } from '@shared/gmv-anomaly';
import { changePct, money, rate } from '@shared/format';
import { DataTable } from '@/components/system';

/** Show both comparisons even when only one crosses its candidate threshold. */
export function AnomalyEvidence({ assessment: a }: { assessment: GmvAnomalyAssessment }) {
  const rows = [
    ...(['day', 'week'] as const).flatMap((key) => {
      const c = a[key];
      return c
        ? [
            {
              id: key,
              label: key === 'day' ? '较前一日' : '较上周同日',
              date: c.period,
              value: c.value,
              change: c.change,
              range: `${rate(c.thresholds.lower)} / +${rate(c.thresholds.upper)}`,
            },
          ]
        : [];
    }),
    ...(a.reference
      ? [
          {
            id: 'reference',
            label: `近${a.reference.sampleCount}个同星期日中位数`,
            date: a.reference.dates.join('、'),
            value: a.reference.median,
            change: a.current == null ? null : a.current / a.reference.median - 1,
            range: `${money(a.reference.lower)} — ${money(a.reference.upper)}`,
          },
        ]
      : []),
  ];
  return (
    <section aria-label="多基线异动核验">
      <p>
        <strong>{anomalyAssessmentText(a)}</strong> · 当日 GMV {money(a.current)}
      </p>
      <DataTable
        rows={rows}
        columns={[
          { key: 'label', header: '比较基准', minWidth: 160, render: (r) => <span title={r.date}>{r.label}</span> },
          { key: 'value', header: '基准 GMV', numeric: true, render: (r) => money(r.value) },
          { key: 'change', header: '变化', numeric: true, render: (r) => changePct(r.change) },
          { key: 'range', header: '下降 / 上涨阈值或正常区间', numeric: true, minWidth: 170, render: (r) => r.range },
        ]}
      />
      <p className="daily-muted">
        环比、同比阈值取此前12个完整业务周的P5/P95及±10%门槛。同星期正常区间为近四次中位数 ±
        max（中位数×10%，3×1.4826×MAD），至少需三次有效读数；区间是监测参考，不是统计置信区间。
      </p>
    </section>
  );
}
