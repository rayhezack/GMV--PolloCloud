import type { DashboardPlatform, GmvAnomalyAlert } from '../shared/api.interface';
import {
  GMV_ANOMALY_METHOD,
  type GmvAnomalyAssessment,
  type GmvAnomalyComparison,
  type GmvWeekdayReference,
} from '../shared/gmv-anomaly.ts';

type Point = { period: string; value: number };
const shift = (d: string, n: number) =>
  new Date(Date.parse(d + 'T00:00:00Z') + n * 86400000).toISOString().slice(0, 10);
const weekStart = (d: string) => shift(d, -((new Date(d + 'T00:00:00Z').getUTCDay() + 1) % 7));
function quantile(values: number[], p: number) {
  const sorted = [...values].sort((a, b) => a - b);
  const position = (sorted.length - 1) * p,
    lower = Math.floor(position),
    upper = Math.ceil(position);
  return sorted[lower] + (sorted[upper] - sorted[lower]) * (position - lower);
}
/** Every reference precedes the date being assessed. Missing dates are never filled with zero. */
export function assessDailyGmv(points: Point[], period: string, platform: DashboardPlatform) {
  const byDay = new Map(
    points
      .filter((p) => p.period <= period && Number.isFinite(p.value) && p.value >= 0)
      .map((p) => [p.period, p.value]),
  );
  const current = byDay.get(period) ?? null;
  const assessment: GmvAnomalyAssessment = {
    method: GMV_ANOMALY_METHOD,
    platform,
    period,
    current,
    status: 'inconclusive',
    reason: 'missing_comparison',
    day: null,
    week: null,
    reference: null,
  };
  const alerts: GmvAnomalyAlert[] = [];
  const previous = byDay.get(shift(period, -1)),
    priorWeek = byDay.get(shift(period, -7));
  if (current == null || previous == null || priorWeek == null || previous <= 0 || priorWeek <= 0)
    return { assessment, alerts };
  // Fit only complete Saturday–Friday weeks preceding the target business week.
  const targetWeek = weekStart(period);
  const weeks = [...new Set([...byDay.keys()].map(weekStart))]
    .filter((w) => w < targetWeek && Array.from({ length: 7 }, (_, i) => shift(w, i)).every((d) => byDay.has(d)))
    .sort()
    .slice(-12);
  if (weeks.length < 12) {
    assessment.reason = 'insufficient_history';
    return { assessment, alerts };
  }
  const historyDates = weeks.flatMap((w) => Array.from({ length: 7 }, (_, i) => shift(w, i)));
  const history = (offset: number) =>
    historyDates.flatMap((d) => {
      const value = byDay.get(d)!,
        before = byDay.get(shift(d, -offset));
      return before != null && before > 0 ? [value / before - 1] : [];
    });
  const comparison = (offset: number, value: number): GmvAnomalyComparison | null => {
    const samples = history(offset);
    if (samples.length < 8) return null;
    const thresholds = {
      upper: Math.max(0.1, quantile(samples, 0.95)),
      lower: Math.min(-0.1, quantile(samples, 0.05)),
    };
    const change = current / value - 1;
    return {
      period: shift(period, -offset),
      value,
      change,
      thresholds,
      historyCount: samples.length,
      triggeredDirection: change >= thresholds.upper ? 'up' : change <= thresholds.lower ? 'down' : null,
    };
  };
  const reference = (date: string): GmvWeekdayReference | null => {
    const dates = [1, 2, 3, 4].map((i) => shift(date, -7 * i)).filter((d) => byDay.has(d));
    if (dates.length < 3) return null;
    const values = dates.map((d) => byDay.get(d)!);
    const median = quantile(values, 0.5);
    if (median <= 0) return null;
    // Robust to one large order / one unusual week; ±10% is the minimum tolerance.
    const margin = Math.max(
      median * 0.1,
      3 *
        1.4826 *
        quantile(
          values.map((v) => Math.abs(v - median)),
          0.5,
        ),
    );
    return { median, lower: Math.max(0, median - margin), upper: median + margin, sampleCount: dates.length, dates };
  };
  assessment.day = comparison(1, previous);
  assessment.week = comparison(7, priorWeek);
  assessment.reference = reference(period);
  const { day, week, reference: normal } = assessment;
  if (!day || !week || !normal) {
    assessment.reason = 'insufficient_history';
    return { assessment, alerts };
  }
  const outside = (value: number, ref: GmvWeekdayReference) =>
    value > ref.upper ? 'up' : value < ref.lower ? 'down' : null;
  const levelDirection = outside(current, normal);
  // A DoD candidate needs at least ±10% same-direction WoW support. A WoW
  // candidate needs independent same-weekday level confirmation. Opposing
  // baselines never produce two contradictory diagnoses for the same day.
  const confirmed = (
    [
      ['day', day],
      ['week', week],
    ] as const
  ).filter(
    ([window, c]) =>
      c.triggeredDirection &&
      c.triggeredDirection === levelDirection &&
      (window === 'week' || (c.triggeredDirection === 'up' ? week.change >= 0.1 : week.change <= -0.1)),
  );
  if (confirmed.length) {
    assessment.status = 'anomaly';
    assessment.reason = 'confirmed';
    for (const [window, c] of confirmed)
      alerts.push({
        platform,
        metric: 'totalGmv',
        period,
        baselinePeriod: c.period,
        window,
        direction: c.triggeredDirection!,
        change: c.change,
        threshold: c.triggeredDirection === 'up' ? c.thresholds.upper : c.thresholds.lower,
        currentDailyAvg: current,
        previousDailyAvg: c.value,
        historyCount: c.historyCount,
        baselineWindow: '12_complete_weeks',
        validation: assessment,
      });
  } else {
    const priorReference = reference(shift(period, -1));
    const priorDirection = priorReference ? outside(previous, priorReference) : null;
    const highBase =
      !levelDirection && day.triggeredDirection === 'down' && priorDirection === 'up' && week.change > -0.1;
    const lowBase =
      !levelDirection && day.triggeredDirection === 'up' && priorDirection === 'down' && week.change < 0.1;
    assessment.status = highBase || lowBase ? 'base_effect' : 'normal';
    assessment.reason = highBase
      ? 'high_base_return'
      : lowBase
        ? 'low_base_return'
        : day.triggeredDirection || week.triggeredDirection
          ? 'baseline_conflict'
          : 'within_range';
  }
  return { assessment, alerts };
}

/** Re-evaluate calendar history with the same policy; saved old reports cannot create red rings. */
export function detectGmvAnomalies(
  rows: Array<{ period: unknown; platform: unknown; gmv_usd: unknown }>,
  latestDay: string,
  scope: DashboardPlatform,
) {
  const alerts: GmvAnomalyAlert[] = [],
    assessments: GmvAnomalyAssessment[] = [],
    anomalyDates: string[] = [];
  const monitoredPlatforms: DashboardPlatform[] = [];
  for (const platform of ['all', 'web', 'app'] as const) {
    const byDay = new Map<string, number>();
    for (const r of rows) {
      if (r.platform !== platform || r.gmv_usd == null || !Number.isFinite(Number(r.gmv_usd))) continue;
      const d = String(r.period);
      byDay.set(d, (byDay.get(d) ?? 0) + Number(r.gmv_usd));
    }
    const points = [...byDay].map(([period, value]) => ({ period, value }));
    const result = assessDailyGmv(points, latestDay, platform);
    assessments.push(result.assessment);
    alerts.push(...result.alerts);
    if (result.assessment.status !== 'inconclusive') monitoredPlatforms.push(platform);
    if (platform === scope)
      for (let i = 89; i >= 0; i--) {
        const d = shift(latestDay, -i);
        if (assessDailyGmv(points, d, platform).alerts.length) anomalyDates.push(d);
      }
  }
  return {
    latestWeek: '',
    latestDay,
    method: GMV_ANOMALY_METHOD,
    monitoredPlatforms,
    assessments,
    anomalyDates,
    alerts,
  };
}
