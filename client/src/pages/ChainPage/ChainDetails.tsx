import { chainAccounting, preciseFactorValue } from '@shared/chain-accounting';
import { ArrowDownToLine } from 'lucide-react';
import type { ChainComparison } from '@shared/chain-comparison';
import { paymentPenetrationFactor } from '@shared/chain-penetration';
import { metricDifference, share } from '@shared/format';
import { Modal, DataTable, PeriodHeading } from '@/components/system';

export function ChainDetails({
  data,
  open,
  onOpenChange,
  onExport,
}: {
  data: ChainComparison;
  open: boolean;
  onOpenChange: (open: boolean) => void;
  onExport: () => void;
}) {
  const accounting = chainAccounting(data);
  const penetration =
    data.comparison.chainType === 'active'
      ? (data.penetration ?? paymentPenetrationFactor(data.factors, data.total?.delta))
      : null;
  const factorRows = penetration
    ? [
        ...data.factors.slice(0, 1).map((item) => ({ ...item, id: item.key, residual: false })),
        {
          ...penetration,
          id: penetration.key,
          label: `${penetration.label}（三率汇总）`,
          residual: false,
        },
        ...data.factors.slice(1).map((item) => ({ ...item, id: item.key, residual: false })),
      ]
    : data.factors.map((item) => ({ ...item, id: item.key, residual: false }));
  const rows = [
    ...factorRows,
    ...(data.residual
      ? [
          {
            ...data.residual,
            id: 'residual',
            label: '未归因差额（覆盖参考）',
            unit: 'currency' as const,
            residual: true,
          },
        ]
      : []),
  ];
  return (
    <Modal open={open} onOpenChange={onOpenChange} title="收入变化明细" width={960}>
      <div className="chain-detail-toolbar">
        <button type="button" className="v62-button" onClick={onExport} disabled={!rows.length}>
          <ArrowDownToLine size={16} />
          导出明细
        </button>
      </div>
      <div className="chain-accounting" aria-label="金额与贡献度核对">
        <p>因子乘积 = 链路 GMV，各因子贡献度合计100%。未归因差额仅作覆盖参考。以下保留原始精度，率以小数参与相乘。</p>
        {(['baseline', 'current'] as const).map((side) => (
          <div key={side}>
            <strong>
              {side === 'baseline' ? '基准期' : '分析期'} · {data.comparison.mode === 'week' ? '日均' : '单日'}
            </strong>
            <p className="chain-accounting-formula">
              {data.factors.map((f) => preciseFactorValue(f[side])).join(' × ')} ={' '}
              {preciseFactorValue(accounting.product[side])}
            </p>
            {penetration && (
              <p className="chain-accounting-formula">
                主动付费渗透率 = 曝光率 × 提交率 × 支付率 = {preciseFactorValue(penetration[side])}
              </p>
            )}
            {data.paymentTotal && (
              <p className="chain-accounting-formula">
                覆盖参考：链路 {preciseFactorValue(accounting[side])} + 未归因差额{' '}
                {preciseFactorValue(data.residual?.[side] ?? 0)} = 支付结果{' '}
                {preciseFactorValue(data.paymentTotal[side])}
              </p>
            )}
          </div>
        ))}
        <p>
          因子贡献度合计：
          {data.total?.delta
            ? share(
                data.factors.reduce((n, f) => n + (f.contribution ?? 0), 0),
                6,
              )
            : '链路净变化为零，不计算'}
          。未归因差额不参与贡献度计算。
        </p>
      </div>
      <div className="chain-detail-table">
        <DataTable
          rows={rows}
          columns={[
            { key: 'label', header: '过程指标（率为小数）', minWidth: 196, render: (row) => row.label },
            {
              key: 'baseline',
              header: <PeriodHeading label="基准期" dates={data.dates.baseline} mode={data.comparison.mode} />,
              numeric: true,
              minWidth: 100,
              render: (row) => <span title={preciseFactorValue(row.baseline)}>{preciseFactorValue(row.baseline)}</span>,
            },
            {
              key: 'current',
              header: <PeriodHeading label="分析期" dates={data.dates.analysis} mode={data.comparison.mode} />,
              numeric: true,
              minWidth: 100,
              render: (row) => <span title={preciseFactorValue(row.current)}>{preciseFactorValue(row.current)}</span>,
            },
            {
              key: 'change',
              header: '绝对变化',
              numeric: true,
              minWidth: 100,
              render: (row) => (row.residual ? '—' : metricDifference(row.baseline, row.current, row.unit)),
            },
            {
              key: 'relativeChange',
              header: '相对变化',
              numeric: true,
              minWidth: 104,
              render: (row) =>
                row.residual || row.unit === 'rate'
                  ? '—'
                  : share(row.baseline ? (row.current - row.baseline) / row.baseline : null),
            },
            {
              key: 'effect',
              header: 'GMV 贡献',
              numeric: true,
              minWidth: 100,
              render: (row) => (row.residual ? '—' : preciseFactorValue(row.effect)),
            },
            {
              key: 'share',
              header: '贡献度',
              numeric: true,
              minWidth: 100,
              render: (row) => (row.residual ? '—' : share(row.contribution, 6)),
            },
          ]}
        />
      </div>
    </Modal>
  );
}
