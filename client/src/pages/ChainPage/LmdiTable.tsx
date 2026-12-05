import { useEffect, useState } from 'react';
import {
  contributionScales,
  type ChainComparison,
  type ChainFactor,
} from '@shared/chain-comparison';
import {
  PAYMENT_PENETRATION_CHILD_KEYS,
  PAYMENT_PENETRATION_KEY,
  paymentPenetrationFactor,
} from '@shared/chain-penetration';
import { chainFactorValue, preciseFactorValue } from '@shared/chain-accounting';
import { metricValue, metricChange, signedMoney } from '@shared/format';
import { DataTable, DivergingBar, InfoTip, PanelHeader, PeriodHeading } from '@/components/system';
import { ChevronDown, ChevronRight, Table2 } from 'lucide-react';

type Props = {
  data: ChainComparison;
  factor?: ChainFactor;
  onChoose: (key: string) => void;
  onExport: () => void;
};
type LmdiRow = {
  id: string;
  kind: 'total' | 'child' | 'residual';
  label: string;
  unit: ChainFactor['unit'];
  baseline: number | null;
  current: number | null;
  effect: number | null;
  contribution: number | null;
  isPenetrationParent?: boolean;
  subFactor?: boolean;
};
export default function LmdiTable({ data, factor, onChoose, onExport }: Props) {
  const { mode, chainType } = data.comparison;
  const [penetrationExpanded, setPenetrationExpanded] = useState(true);
  const childKeys = new Set<string>(PAYMENT_PENETRATION_CHILD_KEYS);
  useEffect(() => {
    if (factor?.key && childKeys.has(factor.key)) setPenetrationExpanded(true);
  }, [factor?.key]);
  const penetration =
    chainType === 'active' ? (data.penetration ?? paymentPenetrationFactor(data.factors, data.total?.delta)) : null;
  const scales = contributionScales({ ...data, penetration: penetration ?? undefined }, factor?.key || '');
  const rootScale = Math.max(scales.root, Math.abs(penetration?.contribution ?? 0));
  const factorRows: LmdiRow[] =
    chainType === 'active' && penetration
      ? data.factors.flatMap<LmdiRow>((f) => {
          if (f.key === PAYMENT_PENETRATION_CHILD_KEYS[0]) {
            const parentRow: LmdiRow = {
              ...penetration,
              id: PAYMENT_PENETRATION_KEY,
              kind: 'child',
              isPenetrationParent: true,
            };
            if (!penetrationExpanded) return [parentRow];
            const subRows: LmdiRow[] = PAYMENT_PENETRATION_CHILD_KEYS.flatMap((key) => {
              const item = data.factors.find((entry) => entry.key === key);
              return item ? [{ ...item, id: item.key, kind: 'child', subFactor: true }] : [];
            });
            return [parentRow, ...subRows];
          }
          if (childKeys.has(f.key)) return [];
          return [{ ...f, id: f.key, kind: 'child' }];
        })
      : data.factors.map((f) => ({ ...f, id: f.key, kind: 'child' as const }));
  const roots: LmdiRow[] = [
    {
      id: 'total',
      kind: 'total' as const,
      label:
        data.comparison.lifecycle || data.comparison.countryTier || data.comparison.planTier
          ? '所选链路 GMV'
          : chainType === 'active'
            ? '主动付费链路 GMV'
            : '自动续订链路 GMV',
      unit: 'currency' as const,
      baseline: data.total!.baseline,
      current: data.total!.current,
      effect: data.total!.delta,
      contribution: data.total!.delta === 0 ? null : 1,
    },
    ...factorRows,
    ...(data.residual
      ? [
          {
            id: 'residual',
            kind: 'residual' as const,
            label: '未归因差额（覆盖参考）',
            unit: 'currency' as const,
            ...data.residual,
          },
        ]
      : []),
  ];
  const explanation = (
    <>
      主动付费：DAU × 主动付费渗透率（= 付费墙曝光率 × 付费墙提交率 × 提交支付率）× 客单价。主动付费渗透率汇总三项子率的
      GMV 贡献与贡献度，不与子项重复累计。自动续订：到期用户数 × 续订率 × 续订客单价。贡献度 = 因子 GMV 贡献 ÷ 当前所选链路
      GMV 的有符号净变化，各基础因子合计100%；链路净变化为零时显示—。未归因差额仅用于核对链路与支付结果的覆盖情况，不参与拆解和贡献度计算。
      周比较按相同业务日取日均。点击过程指标查看对应趋势。
    </>
  );
  return (
    <section className="chain-lmdi-panel">
      <PanelHeader
        title="收入变化拆解"
        unit={`${mode === 'week' ? '日均' : '单日'} · USD`}
        info={explanation}
        tools={
          <button className="v62-icon-button" aria-label="导出收入变化明细" onClick={onExport}>
            <Table2 size={17} strokeWidth={1.7} />
          </button>
        }
      />
      <DataTable
        rows={roots}
        columns={[
          {
            key: 'label',
            minWidth: 152,
            header: '过程指标',
            render: (r) =>
              r.isPenetrationParent ? (
                <span className="chain-factor-group">
                  <button
                    type="button"
                    className="chain-factor-toggle"
                    aria-label={penetrationExpanded ? '收起主动付费渗透率子项' : '展开主动付费渗透率子项'}
                    aria-expanded={penetrationExpanded}
                    onClick={() => setPenetrationExpanded((open) => !open)}
                  >
                    {penetrationExpanded ? (
                      <ChevronDown size={14} aria-hidden="true" />
                    ) : (
                      <ChevronRight size={14} aria-hidden="true" />
                    )}
                  </button>
                  <button
                    type="button"
                    className="chain-factor chain-factor-summary"
                    data-selected={r.id === factor?.key}
                    aria-pressed={r.id === factor?.key}
                    onClick={() => onChoose(r.id)}
                  >
                    {r.label}
                  </button>
                  <InfoTip label="主动付费渗透率拆解口径">
                    主动付费 UV ÷ 注册访问 UV = 付费墙曝光率 × 付费墙提交率 × 提交支付率。GMV 贡献与贡献度为三项子率之和，不与子项重复累计。
                  </InfoTip>
                </span>
              ) : r.kind === 'child' ? (
                <button
                  type="button"
                  className={r.subFactor ? 'chain-factor chain-factor-sub' : 'chain-factor'}
                  data-selected={r.id === factor?.key}
                  aria-pressed={r.id === factor?.key}
                  onClick={() => onChoose(r.id)}
                >
                  {r.label}
                </button>
              ) : (
                <span>
                  {r.label}
                  {r.kind === 'total' && (
                    <InfoTip label="链路GMV口径">来自链路表，与因子乘积及同范围人群/套餐下钻金额一致。</InfoTip>
                  )}
                  {r.kind === 'residual' && (
                    <InfoTip>支付结果GMV − 链路GMV，仅用于查看覆盖情况，不计算GMV贡献或贡献度。</InfoTip>
                  )}
                </span>
              ),
          },
          {
            key: 'baseline',
            header: <PeriodHeading label="基准期" dates={data.dates.baseline} mode={mode} />,
            numeric: true,
            minWidth: 74,
            render: (r) => (
              <span title={preciseFactorValue(r.baseline)}>
                {r.kind === 'child' ? chainFactorValue(r.baseline, r.unit, mode) : metricValue(r.baseline, r.unit)}
              </span>
            ),
          },
          {
            key: 'current',
            header: <PeriodHeading label="分析期" dates={data.dates.analysis} mode={mode} />,
            numeric: true,
            minWidth: 74,
            render: (r) => (
              <span title={preciseFactorValue(r.current)}>
                {r.kind === 'child' ? chainFactorValue(r.current, r.unit, mode) : metricValue(r.current, r.unit)}
              </span>
            ),
          },
          {
            key: 'change',
            header: '变化',
            numeric: true,
            minWidth: 76,
            render: (r) => (r.kind === 'residual' ? '—' : metricChange(r.baseline, r.current, r.unit)),
          },
          {
            key: 'effect',
            header: 'GMV 贡献',
            numeric: true,
            minWidth: 76,
            render: (r) => (
              <span
                data-effect={
                  r.kind === 'residual'
                    ? 'residual'
                    : r.effect == null
                      ? 'neutral'
                      : r.effect < 0
                        ? 'negative'
                        : 'positive'
                }
              >
                {r.kind === 'residual' ? '—' : signedMoney(r.effect)}
              </span>
            ),
          },
          {
            key: 'share',
            header: (
              <span>
                贡献度
                <InfoTip label="贡献度合计口径">
                  分母为当前所选链路GMV净变化，各基础因子贡献度合计100%；主动付费渗透率为三项子率之和，不重复累计。未归因差额只反映覆盖，不参与计算。显示舍入可能有尾差，可打开明细核对完整精度。
                </InfoTip>
              </span>
            ),
            numeric: true,
            minWidth: 140,
            render: (r) =>
              r.kind === 'total' ? (
                <span className="v62-total-share">{data.total!.delta === 0 ? '—' : '100%'}</span>
              ) : r.kind === 'residual' ? (
                <span>—</span>
              ) : (
                <DivergingBar
                  effect={r.effect}
                  value={r.contribution}
                  scaleMax={rootScale}
                  variant="root"
                />
              ),
          },
        ]}
      />
    </section>
  );
}
