import type { DashboardGmvAnomalyResponse, DashboardPlatform, OverviewTrendPoint } from '@shared/api.interface';
import { count, day, money, rate, share, signedMoney, signedPp } from '../../../../shared/format.ts';
import { paymentChanges } from '../../../../shared/home-attribution.ts';

export type PulseSpecialistId = 'cloud' | 'bean' | 'clover' | 'drop';
export type PulseMood = 'happy' | 'excited' | 'care';
export type PulseAttrMode = 'payment' | 'chain' | 'renewal';
export type PulseHomeMetric = 'totalGmv' | 'activeGmv' | 'renewalGmv' | 'renewalRate';

export interface PulseSpecialistMeta {
  id: PulseSpecialistId;
  label: string;
  hint: string;
  colorVar: string;
  eyeOffset: { x: number; y: number };
}

export const PULSE_SQUAD_ORDER: readonly PulseSpecialistId[] = ['cloud', 'bean', 'clover', 'drop'];

export const PULSE_SQUAD: Record<PulseSpecialistId, PulseSpecialistMeta> = {
  cloud: {
    id: 'cloud',
    label: '大盘分析师',
    hint: '大盘分析师 · 全端 GMV 与结构总览',
    colorVar: 'var(--pulse-cloud)',
    eyeOffset: { x: 2.2, y: 1.4 },
  },
  bean: {
    id: 'bean',
    label: '链路分析师',
    hint: '链路分析师 · 主动付费与支付链路',
    colorVar: 'var(--pulse-bean)',
    eyeOffset: { x: 4.8, y: 1.0 },
  },
  clover: {
    id: 'clover',
    label: '续订分析师',
    hint: '续订分析师 · 自动续订与到期队列',
    colorVar: 'var(--pulse-clover)',
    eyeOffset: { x: 1.5, y: 0.5 },
  },
  drop: {
    id: 'drop',
    label: '异动分析师',
    hint: '异动分析师 · 多基线异动交叉核验',
    colorVar: 'var(--pulse-drop)',
    eyeOffset: { x: 1.2, y: 4.5 },
  },
};

type AnomalyAlert = DashboardGmvAnomalyResponse['alerts'][number];

const platformLabel = (platform: DashboardPlatform) => ({ all: '全端', web: 'Web ', app: 'App ' })[platform];

const ratioDelta = (curr?: number | null, prev?: number | null): number | null => {
  if (curr == null || prev == null || !Number.isFinite(curr) || !Number.isFinite(prev) || prev === 0) return null;
  return curr / prev - 1;
};

const ppDelta = (curr?: number | null, prev?: number | null): number | null => {
  if (curr == null || prev == null || !Number.isFinite(curr) || !Number.isFinite(prev)) return null;
  return curr - prev;
};

const pctAbs = (ratio: number) => `${Math.abs(ratio * 100).toFixed(1)}%`;

interface PayDriverAnalysis {
  flat: boolean;
  core?: { label: string; amount: number };
  secondary?: { label: string; amount: number };
  opposite?: { label: string; amount: number };
  clause: string;
}

function analyzePayDrivers(
  current: OverviewTrendPoint | undefined,
  baseline: OverviewTrendPoint | undefined,
  targetMetric: 'totalGmv' | 'activeGmv',
): PayDriverAnalysis {
  if (!current || !baseline) return { flat: false, clause: '' };
  const net = current[targetMetric] - baseline[targetMetric];
  if (!Number.isFinite(net)) return { flat: false, clause: '' };
  if (Math.abs(net) < 1) return { flat: true, clause: '' };

  const raw = (paymentChanges(current, baseline, targetMetric) ?? []).filter(
    (item) => item.kind !== 'residual' && item.id !== 'unclassified' && Number.isFinite(item.amount) && item.amount !== 0,
  );
  // Fallback to result-level active vs auto-renewal split when pay-type breakdown is absent on totalGmv.
  const rows =
    raw.length > 0
      ? raw
      : targetMetric === 'totalGmv'
        ? [
            { label: '主动付费', amount: current.activeGmv - baseline.activeGmv },
            { label: '自动续订', amount: current.renewalGmv - baseline.renewalGmv },
          ]
            .filter((item) => Number.isFinite(item.amount) && Math.abs(item.amount) >= 1)
            .sort((a, b) => Math.abs(b.amount) - Math.abs(a.amount))
        : [];

  if (!rows.length) return { flat: false, clause: '' };

  const isUp = net > 0;
  const sameDir = rows.filter((item) => (isUp ? item.amount > 0 : item.amount < 0));
  const opposite = rows.find((item) => (isUp ? item.amount < 0 : item.amount > 0));
  const core = sameDir[0];
  const secondary = sameDir[1];
  const dirWord = isUp ? '增量' : '拖累';
  const netWord = isUp ? '净增' : '净降';

  let clause = '';
  if (core && secondary) {
    const combinedRatio = (core.amount + secondary.amount) / net;
    if (combinedRatio > 1.005) {
      clause = opposite
        ? `${dirWord}集中在${core.label}（${signedMoney(core.amount)}）与${secondary.label}（${signedMoney(secondary.amount)}），${opposite.label}（${signedMoney(opposite.amount)}）形成对冲`
        : `${dirWord}集中在${core.label}（${signedMoney(core.amount)}）与${secondary.label}（${signedMoney(secondary.amount)}），其余分项存在反向对冲`;
    } else {
      clause = `核心${dirWord}来自${core.label}（${signedMoney(core.amount)}，占${netWord} ${pctAbs(core.amount / net)}），次要为${secondary.label}（${signedMoney(secondary.amount)}，占 ${pctAbs(secondary.amount / net)}）`;
    }
  } else if (core) {
    const coreRatio = core.amount / net;
    if (coreRatio > 1.005) {
      clause = opposite
        ? `唯一同向${dirWord}为${core.label}（${signedMoney(core.amount)}），${opposite.label}（${signedMoney(opposite.amount)}）形成对冲`
        : `主要${dirWord}来自${core.label}（${signedMoney(core.amount)}），其余分项存在反向对冲`;
    } else {
      clause = `主要${dirWord}来自${core.label}（${signedMoney(core.amount)}，占${netWord} ${pctAbs(coreRatio)}）`;
    }
  }

  return { flat: false, core, secondary, opposite, clause };
}

export function resolvePulseSpecialist({
  metric,
  attrMode,
  hasAnomaly,
}: {
  metric: PulseHomeMetric;
  attrMode: PulseAttrMode;
  hasAnomaly: boolean;
}): PulseSpecialistId {
  if (metric === 'activeGmv' || attrMode === 'chain') return 'bean';
  if (metric === 'renewalGmv' || metric === 'renewalRate' || attrMode === 'renewal') return 'clover';
  if (hasAnomaly) return 'drop';
  return 'cloud';
}

export function resolvePulseMood({
  specialist,
  current,
  previous,
  primaryAlert,
}: {
  specialist: PulseSpecialistId;
  current?: OverviewTrendPoint;
  previous?: OverviewTrendPoint;
  primaryAlert?: AnomalyAlert;
}): PulseMood {
  if (specialist === 'drop' && primaryAlert) {
    return primaryAlert.direction === 'down' ? 'care' : 'excited';
  }
  if (specialist === 'bean') {
    const pct = ratioDelta(current?.activeGmv, previous?.activeGmv);
    if (pct != null && pct <= -0.08) return 'care';
    if (pct != null && pct >= 0.2) return 'excited';
    return 'happy';
  }
  if (specialist === 'clover') {
    const diff = ppDelta(current?.renewalRate, previous?.renewalRate);
    if (diff != null && diff <= -0.015) return 'care';
    if (diff != null && diff >= 0.028) return 'excited';
    return 'happy';
  }
  const pct = ratioDelta(current?.totalGmv, previous?.totalGmv);
  if (pct != null && pct <= -0.1) return 'care';
  if (pct != null && pct >= 0.18) return 'excited';
  return 'happy';
}

export type PulseGuideAction =
  | { id: string; label: string; kind: 'chain'; chainType: 'active' | 'renewal'; baselineDate?: string; primary?: boolean }
  | { id: string; label: string; kind: 'payment'; payType?: string; income?: 'ALL' | 'ACTIVE_PAYMENT' | 'AUTO_RENEWAL'; primary?: boolean }
  | { id: string; label: string; kind: 'evidence'; primary?: boolean }
  | { id: string; label: string; kind: 'actions'; primary?: boolean }
  | { id: string; label: string; kind: 'date'; date: string; primary?: boolean }
  | { id: string; label: string; kind: 'report'; primary?: boolean }
  | { id: string; label: string; kind: 'data'; primary?: boolean };

export interface PulseBriefing {
  specialist: PulseSpecialistId;
  mood: PulseMood;
  headline: string;
  badgeText: string;
  badgeTone: 'pos' | 'neg' | 'accent';
  summary: string;
  promptHint: string;
  guides: PulseGuideAction[];
}

export function buildPulseBriefing({
  selectedDay,
  platform,
  metric,
  attrMode,
  current,
  previous,
  previousDay,
  alerts,
  latestAnomalyDate,
  monitorAvailable = false,
}: {
  selectedDay: string;
  platform: DashboardPlatform;
  metric: PulseHomeMetric;
  attrMode: PulseAttrMode;
  current?: OverviewTrendPoint;
  previous?: OverviewTrendPoint;
  previousDay?: OverviewTrendPoint;
  alerts: readonly AnomalyAlert[];
  latestAnomalyDate?: string;
  monitorAvailable?: boolean;
}): PulseBriefing {
  const dayAlerts = alerts.filter((item) => item.period === selectedDay && item.platform === platform);
  const primaryAlert = dayAlerts.find((item) => item.window === 'week') ?? dayAlerts[0];
  const specialist = resolvePulseSpecialist({ metric, attrMode, hasAnomaly: Boolean(primaryAlert) });
  const mood = resolvePulseMood({ specialist, current, previous, primaryAlert });
  const dateText = selectedDay ? day(selectedDay) : '最近统计日';
  const shortText = selectedDay ? selectedDay.slice(5).replace('-', '/') : '当日';
  const pName = platformLabel(platform);

  const totalPct = ratioDelta(current?.totalGmv, previous?.totalGmv);
  const totalDelta = current && previous ? current.totalGmv - previous.totalGmv : null;
  const activePct = ratioDelta(current?.activeGmv, previous?.activeGmv);
  const activeDelta = current && previous ? current.activeGmv - previous.activeGmv : null;
  const renewalPct = ratioDelta(current?.renewalGmv, previous?.renewalGmv);
  const renewalDelta = current && previous ? current.renewalGmv - previous.renewalGmv : null;
  const renewalPp = ppDelta(current?.renewalRate, previous?.renewalRate);

  if (!current) {
    return {
      specialist,
      mood: 'happy',
      headline: `${dateText} · ${pName}数据待同步`,
      badgeText: '等待同步',
      badgeTone: 'accent',
      summary: '所选统计日暂无完整付费汇总记录，请核对数据覆盖或切换日历日期。',
      promptHint: '提问：当日数据覆盖…',
      guides: [
        { id: 'data', label: '核对数据覆盖', kind: 'data', primary: true },
        { id: 'report', label: '查看诊断报告', kind: 'report' },
      ],
    };
  }

  if (specialist === 'bean') {
    const analysis = analyzePayDrivers(current, previous, 'activeGmv');
    const isDown = activeDelta != null && activeDelta <= -1;
    const isUp = activeDelta != null && activeDelta >= 1;
    const headline =
      activePct != null && activeDelta != null
        ? `${dateText} · ${pName}主动付费 ${share(activePct, 1)}（${signedMoney(activeDelta)}）`
        : `${dateText} · ${pName}主动付费 ${money(current.activeGmv)}`;
    const summary = analysis.flat
      ? '较上周同日基本持平，主动付费各类型增减相互抵消，不计算贡献占比；可下钻支付链路核查流量与转化变化。'
      : analysis.clause
        ? `较上周同日${analysis.clause}；具体由活跃规模、付费墙转化还是客单价驱动，需下钻支付链路核查。`
        : `当日主动付费 ${money(current.activeGmv)}；定位活跃规模、付费墙转化与客单价变化需下钻支付链路核查。`;
    const guides: PulseGuideAction[] = [
      { id: 'chain-active', label: '下钻支付链路', kind: 'chain', chainType: 'active', primary: true },
      {
        id: 'payment-active',
        label: analysis.core ? `查看${analysis.core.label}明细` : '付费类型明细',
        kind: 'payment',
        payType: analysis.core?.label,
        income: 'ACTIVE_PAYMENT',
      },
      primaryAlert && monitorAvailable
        ? { id: 'evidence', label: '异动核验', kind: 'evidence' }
        : { id: 'report', label: '查看诊断报告', kind: 'report' },
    ];
    return {
      specialist,
      mood,
      headline,
      badgeText: isDown ? '主动付费回落' : isUp ? '主动付费上涨' : '主动付费持平',
      badgeTone: isDown ? 'neg' : isUp ? 'pos' : 'accent',
      summary,
      promptHint: '提问：主动付费拆解…',
      guides,
    };
  }

  if (specialist === 'clover') {
    // Strictly keep payment-result renewalGmv and expiry-date renewalRate separate.
    if (metric === 'renewalGmv') {
      const isDown = renewalDelta != null && renewalDelta <= -1;
      const isUp = renewalDelta != null && renewalDelta >= 1;
      const headline =
        renewalPct != null && renewalDelta != null
          ? `${dateText} · ${pName}自动续订 ${share(renewalPct, 1)}（${signedMoney(renewalDelta)}）`
          : `${dateText} · ${pName}自动续订 ${money(current.renewalGmv)}`;
      return {
        specialist,
        mood,
        headline,
        badgeText: isDown ? '自动续订回落' : isUp ? '自动续订上涨' : '自动续订持平',
        badgeTone: isDown ? 'neg' : isUp ? 'pos' : 'accent',
        summary: `支付日自动续订结果金额 ${money(current.renewalGmv)}${renewalDelta != null ? `（较上周同日 ${signedMoney(renewalDelta)}）` : ''}；结果金额不含到期队列分母，定位到期人数、续订率与客单价需下钻独立续订链路。`,
        promptHint: '提问：自动续订拆解…',
        guides: [
          { id: 'chain-renewal', label: '下钻续订链路', kind: 'chain', chainType: 'renewal', primary: true },
          { id: 'payment-renewal', label: '自动续订明细', kind: 'payment', income: 'AUTO_RENEWAL' },
          { id: 'report', label: '查看诊断报告', kind: 'report' },
        ],
      };
    }

    const hasRate = current.renewalRate != null && Number.isFinite(current.renewalRate);
    if (!hasRate) {
      return {
        specialist,
        mood: 'happy',
        headline: `${dateText} · ${pName}到期续订率未覆盖`,
        badgeText: '口径未覆盖',
        badgeTone: 'accent',
        summary: '当日到期续订率暂无记录（—，2026-05-26 前未覆盖，不补零也不混入旧源），请切换日期或核对口径说明。',
        promptHint: '提问：续订覆盖范围…',
        guides: [
          { id: 'data-renewal', label: '核对续订口径', kind: 'data', primary: true },
          { id: 'chain-renewal', label: '下钻续订链路', kind: 'chain', chainType: 'renewal' },
        ],
      };
    }

    const isDown = renewalPp != null && renewalPp < -0.005;
    const isUp = renewalPp != null && renewalPp > 0.005;
    return {
      specialist,
      mood,
      headline: `${dateText} · ${pName}到期续订率 ${rate(current.renewalRate)}${renewalPp != null ? `（${signedPp(renewalPp)}）` : ''}`,
      badgeText: isDown ? '续订率回落' : isUp ? '续订率提升' : '续订率持平',
      badgeTone: isDown ? 'neg' : isUp ? 'pos' : 'accent',
      summary: `按到期日 7d 自动扣费口径，到期续订率 ${rate(current.renewalRate)}${renewalPp != null ? `，较上周同日 ${signedPp(renewalPp)}` : ''}；拆分原订阅档位（Ultra/Pro/Lite）及到期规模、扣费效率变化，需下钻独立续订链路。`,
      promptHint: '提问：续订率拆解…',
      guides: [
        { id: 'chain-renewal', label: '下钻续订链路', kind: 'chain', chainType: 'renewal', primary: true },
        { id: 'payment-renewal', label: '自动续订明细', kind: 'payment', income: 'AUTO_RENEWAL' },
        { id: 'report', label: '查看诊断报告', kind: 'report' },
      ],
    };
  }

  if (specialist === 'drop' && primaryAlert) {
    const isDown = primaryAlert.direction === 'down';
    const isDayWindow = primaryAlert.window === 'day';
    const compLabel = isDayWindow ? '较前一日' : '较上周同日';
    const baselineRow = isDayWindow ? previousDay : previous;
    const analysis = analyzePayDrivers(current, baselineRow, 'totalGmv');
    const alertDelta =
      Number.isFinite(primaryAlert.currentDailyAvg) && Number.isFinite(primaryAlert.previousDailyAvg)
        ? primaryAlert.currentDailyAvg - primaryAlert.previousDailyAvg
        : baselineRow
          ? current.totalGmv - baselineRow.totalGmv
          : null;
    const alertPct = Number.isFinite(primaryAlert.change)
      ? primaryAlert.change
      : ratioDelta(current.totalGmv, baselineRow?.totalGmv);
    const headline =
      alertPct != null && alertDelta != null
        ? `${dateText} · ${pName}大盘 GMV ${share(alertPct, 1)}（${signedMoney(alertDelta)}）`
        : `${dateText} · ${pName}大盘 GMV ${money(current.totalGmv)}`;
    const summary = analysis.clause
      ? `${compLabel}已通过多基线同向确认，${analysis.clause}；具体业务原因待核验基线证据、支付链路与同期产品动作。`
      : `${compLabel}已通过多基线同向确认，具体业务原因待核验基线证据、支付链路与同期产品动作。`;
    const guides: PulseGuideAction[] = monitorAvailable
      ? [
          { id: 'evidence', label: '异动基线核验', kind: 'evidence', primary: true },
          {
            id: 'chain-active',
            label: '下钻支付链路',
            kind: 'chain',
            chainType: 'active',
            baselineDate: primaryAlert.baselinePeriod,
          },
          { id: 'actions', label: '核对同期产品动作', kind: 'actions' },
        ]
      : [
          {
            id: 'chain-active',
            label: '下钻支付链路',
            kind: 'chain',
            chainType: 'active',
            baselineDate: primaryAlert.baselinePeriod,
            primary: true,
          },
          {
            id: 'payment-total',
            label: analysis.core ? `查看${analysis.core.label}明细` : '付费类型明细',
            kind: 'payment',
            payType: analysis.core?.label,
            income: 'ALL',
          },
          { id: 'actions', label: '核对同期产品动作', kind: 'actions' },
        ];
    return {
      specialist,
      mood,
      headline,
      badgeText: isDown ? '确认异常回落' : '确认异常上涨',
      badgeTone: isDown ? 'neg' : 'accent',
      summary,
      promptHint: `提问：${shortText} 异动核查…`,
      guides,
    };
  }

  const analysis = analyzePayDrivers(current, previous, 'totalGmv');
  const isNeg = totalPct != null && totalPct < -0.05;
  const headline =
    totalPct != null && totalDelta != null
      ? `${dateText} · ${pName}大盘 GMV ${share(totalPct, 1)}（${signedMoney(totalDelta)}）`
      : `${dateText} · ${pName}大盘 GMV ${money(current.totalGmv)}`;
  const summary = analysis.flat
    ? '较上周同日基本持平、未触发确认异动，各付费类型增减相互抵消；可按付费类型核对结构变化。'
    : analysis.clause
      ? `较上周同日未触发确认异动，${analysis.clause}；可下钻付费类型或支付链路核查结构与转化。`
      : '较上周同日处于近四周同星期正常波动区间，未触发确认异动；可按付费类型或支付链路继续核查。';
  const guides: PulseGuideAction[] = [
    {
      id: 'payment-total',
      label: analysis.core ? `查看${analysis.core.label}明细` : '付费类型明细',
      kind: 'payment',
      payType: analysis.core?.label,
      income: 'ALL',
      primary: true,
    },
    { id: 'chain-active', label: '下钻支付链路', kind: 'chain', chainType: 'active' },
    latestAnomalyDate && latestAnomalyDate !== selectedDay
      ? {
          id: 'jump-anomaly',
          label: `回看 ${latestAnomalyDate.slice(5).replace('-', '/')} 确认异动`,
          kind: 'date',
          date: latestAnomalyDate,
        }
      : { id: 'report', label: '查看诊断报告', kind: 'report' },
  ];

  return {
    specialist,
    mood,
    headline,
    badgeText: '正常区间',
    badgeTone: isNeg ? 'accent' : 'pos',
    summary,
    promptHint: `提问：${shortText} 大盘拆解…`,
    guides,
  };
}

export interface PulseCompositionItem {
  id: string;
  label: string;
  amount: number;
  share?: number;
}

export interface PulseAnswer {
  specialist: PulseSpecialistId;
  title: string;
  body: string;
  action?: {
    label: string;
    kind: 'specialist' | 'date' | 'report' | 'chain' | 'payment';
    specialist?: PulseSpecialistId;
    date?: string;
    chainType?: 'active' | 'renewal';
    payType?: string;
    income?: 'ALL' | 'ACTIVE_PAYMENT' | 'AUTO_RENEWAL';
  };
}

export function buildPulseWhispers({
  specialist,
  selectedDay,
  current,
  previous,
  composition,
  hasDownAnomaly,
}: {
  specialist: PulseSpecialistId;
  selectedDay: string;
  current?: OverviewTrendPoint;
  previous?: OverviewTrendPoint;
  composition?: readonly PulseCompositionItem[];
  hasDownAnomaly: boolean;
}): string[] {
  const role = PULSE_SQUAD[specialist].label;
  const shortText = selectedDay ? selectedDay.slice(5).replace('-', '/') : '当日';
  if (!current) {
    return [`${role}：${shortText} 数据待同步`, '按 ⌘K 向 Pulse 提问或快速跳转分析页'];
  }
  const top = composition?.length
    ? [...composition].filter((item) => item.id !== '未分类差额').sort((a, b) => b.amount - a.amount)[0]
    : undefined;
  const totalPct = ratioDelta(current.totalGmv, previous?.totalGmv);
  if (hasDownAnomaly) {
    return [
      `${role}：${shortText} 已确认异常回落，可点下方入口核验基线与链路`,
      `${role}：可切至链路分析师查看主动付费拆解与支付链路`,
      '点击右侧专员图标，可切换大盘、链路、续订与异动视角',
    ];
  }
  return [
    top
      ? `${role}：${shortText} ${top.label}占比最高，单日 ${money(top.amount)}`
      : `${role}：${shortText} 大盘 GMV ${money(current.totalGmv)}`,
    `${role}：较上周同日 ${share(totalPct, 1)}，点下方引导入口可直接下钻`,
    '按 ⌘K 向 Pulse 提问，或点右侧专员图标切换分析视角',
  ];
}

export function buildPulseAnswer({
  query,
  selectedDay,
  platform,
  current,
  previous,
  alerts,
  composition,
  latestAnomalyDate,
}: {
  query: string;
  selectedDay: string;
  platform: DashboardPlatform;
  current?: OverviewTrendPoint;
  previous?: OverviewTrendPoint;
  alerts: readonly AnomalyAlert[];
  composition?: readonly PulseCompositionItem[];
  latestAnomalyDate?: string;
}): PulseAnswer {
  const q = query.trim().toLowerCase();
  const pName = platformLabel(platform);
  const dateText = selectedDay ? day(selectedDay) : '最近统计日';

  if (!current) {
    return {
      specialist: 'cloud',
      title: `${dateText} · 暂无可计算数据`,
      body: '当前选中统计日尚未读取到完整付费数据，请核对数据覆盖或切换日期后重试。',
    };
  }

  const dayAlerts = alerts.filter((item) => item.period === selectedDay && item.platform === platform);
  const totalDelta = previous ? current.totalGmv - previous.totalGmv : null;
  const totalPct = ratioDelta(current.totalGmv, previous?.totalGmv);
  const activeDelta = previous ? current.activeGmv - previous.activeGmv : null;
  const activePct = ratioDelta(current.activeGmv, previous?.activeGmv);
  const renewalDelta = previous ? current.renewalGmv - previous.renewalGmv : null;
  const renewalPct = ratioDelta(current.renewalGmv, previous?.renewalGmv);
  const renewalPp = ppDelta(current.renewalRate, previous?.renewalRate);

  if (/异动|异常|跌|降|突降|飙升|暴涨|peak|drop|anomaly/.test(q)) {
    const alert = dayAlerts.find((item) => item.window === 'week') ?? dayAlerts[0];
    if (alert) {
      const dir = alert.direction === 'down' ? '回落' : '上涨';
      const analysis = analyzePayDrivers(current, previous, 'totalGmv');
      return {
        specialist: 'drop',
        title: `${dateText} 确认异常${dir}`,
        body: `${pName}大盘 GMV ${money(current.totalGmv)}，较上周同日 ${share(totalPct, 1)}（${signedMoney(totalDelta)}），已通过多基线同向确认。${analysis.clause ? `${analysis.clause}；` : ''}具体业务原因待核验支付链路与同期产品动作。`,
        action: { label: '下钻支付链路', kind: 'chain', chainType: 'active' },
      };
    }
    if (latestAnomalyDate && latestAnomalyDate !== selectedDay) {
      return {
        specialist: 'drop',
        title: `${dateText} 未触发确认异动`,
        body: `当日${pName}大盘 GMV ${money(current.totalGmv)}（较上周同日 ${share(totalPct, 1)}），未通过多基线异常确认。最近一个确认异动日为 ${day(latestAnomalyDate)}。`,
        action: {
          label: `定位 ${latestAnomalyDate.slice(5).replace('-', '/')} 确认异动`,
          kind: 'date',
          date: latestAnomalyDate,
        },
      };
    }
    return {
      specialist: 'drop',
      title: `${dateText} 未触发确认异动`,
      body: `当日${pName}大盘 GMV ${money(current.totalGmv)}（较上周同日 ${share(totalPct, 1)}），处于近四周同星期正常波动区间内。`,
    };
  }

  if (/续订|留存|renewal/.test(q)) {
    const hasRate = current.renewalRate != null && Number.isFinite(current.renewalRate);
    return {
      specialist: 'clover',
      title: `${dateText} 续订口径核对`,
      body: hasRate
        ? `按到期日 7d 自动扣费口径，${pName}到期续订率 ${rate(current.renewalRate)}（较上周同日 ${signedPp(renewalPp)}）；按支付日口径汇总的自动续订金额为 ${money(current.renewalGmv)}（${share(renewalPct, 1)}，${signedMoney(renewalDelta)}）。两套口径独立解读，排查到期人数、续订率与客单价需下钻独立续订链路。`
        : `${pName}当日到期续订率未覆盖（—，不补零）；支付日自动续订金额为 ${money(current.renewalGmv)}（${share(renewalPct, 1)}，${signedMoney(renewalDelta)}）。`,
      action: { label: '下钻续订链路', kind: 'chain', chainType: 'renewal' },
    };
  }

  if (/主动|转化|链路|订单|付费率|active|chain/.test(q)) {
    const analysis = analyzePayDrivers(current, previous, 'activeGmv');
    const orderInfo = current.activeOrders != null ? `，订单量 ${count(current.activeOrders)} 单` : '';
    return {
      specialist: 'bean',
      title: `${dateText} 主动付费拆解`,
      body: `${pName}主动付费 ${money(current.activeGmv)}（较上周同日 ${share(activePct, 1)}，${signedMoney(activeDelta)}${orderInfo}）。${analysis.clause ? `${analysis.clause}；` : ''}拆分活跃规模、付费墙转化与客单价贡献需下钻支付链路。`,
      action: { label: '下钻支付链路', kind: 'chain', chainType: 'active' },
    };
  }

  const analysis = analyzePayDrivers(current, previous, 'totalGmv');
  const topItems = composition?.length
    ? [...composition]
        .filter((item) => item.id !== '未分类差额')
        .sort((a, b) => b.amount - a.amount)
        .slice(0, 2)
        .map((item) => `${item.label} ${money(item.amount)}`)
        .join('、')
    : '';
  const compSentence = topItems ? `当日规模居前的付费类型为 ${topItems}。` : '';
  return {
    specialist: 'cloud',
    title: `${dateText} ${pName}大盘拆解`,
    body: `大盘 GMV ${money(current.totalGmv)}（较上周同日 ${share(totalPct, 1)}，${signedMoney(totalDelta)}），其中主动付费 ${money(current.activeGmv)}（${share(activePct, 1)}），自动续订 ${money(current.renewalGmv)}（${share(renewalPct, 1)}）。${analysis.clause ? `${analysis.clause}。` : ''}${compSentence}`,
    action: analysis.core
      ? { label: `查看${analysis.core.label}明细`, kind: 'payment', payType: analysis.core.label, income: 'ALL' }
      : { label: '下钻支付链路', kind: 'chain', chainType: 'active' },
  };
}
