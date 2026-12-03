import { chainAccounting, preciseFactorValue } from '@shared/chain-accounting';
import { ArrowDownToLine } from 'lucide-react';
import type { ChainComparison } from '@shared/chain-comparison';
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
  const rows = [
    ...data.factors.map((item) => ({ ...item, id: item.key, residual: false })),
    ...(data.residual
      ? [{ ...data.residual, id: 'residual', label: '来源差额', unit: 'currency' as const, residual: true }]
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
        <p>因子乘积 = 链路 GMV；链路 GMV + 来源差额 = 支付结果 GMV。以下保留原始精度，率以小数参与相乘。</p>
        {(['baseline', 'current'] as const).map((side) => (
          <div key={side}>
            <strong>
              {side === 'baseline' ? '基准期' : '分析期'} · {data.comparison.mode === 'week' ? '日均' : '单日'}
            </strong>
            <p className="chain-accounting-formula">
              {data.factors.map((f) => preciseFactorValue(f[side])).join(' × ')} ={' '}
              {preciseFactorValue(accounting.product[side])}
            </p>
            <p className="chain-accounting-formula">
              链路 {preciseFactorValue(accounting[side])} + 来源差额 {preciseFactorValue(data.residual?.[side] ?? 0)} =
              支付结果 {preciseFactorValue(data.total?.[side] ?? null)}
            </p>
          </div>
        ))}
        <p>
          贡献度核对：因子合计 {share(accounting.contribution, 6)} + 来源差额{' '}
          {share(data.residual?.contribution ?? (data.total?.delta ? 0 : null), 6)} ={' '}
          {data.total?.delta ? '100%' : '净变化为零，不计算'}。
        </p>
      </div>
      <div className="chain-detail-table">
        <DataTable
          rows={rows}
          columns={[
            { key: 'label', header: '过程指标（率为小数）', minWidth: 144, render: (row) => row.label },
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
              render: (row) => preciseFactorValue(row.effect),
            },
            {
              key: 'share',
              header: '贡献度',
              numeric: true,
              minWidth: 100,
              render: (row) => share(row.contribution, 6),
            },
          ]}
        />
      </div>
    </Modal>
  );
}
