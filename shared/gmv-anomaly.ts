import type { DashboardPlatform } from './api.interface';

export const GMV_ANOMALY_METHOD = 'daily_weekly_weekday_confirmed_v2' as const;
export const GMV_ANOMALY_RULE =
  '先筛查日环比和上周同日的动态阈值，再用上周同日方向及近四个同星期日的正常区间交叉确认；单项超阈值不直接判异常。';
export type GmvAnomalyComparison = {
  period: string;
  value: number;
  change: number;
  thresholds: { upper: number; lower: number };
  historyCount: number;
  triggeredDirection: 'up' | 'down' | null;
};
export type GmvWeekdayReference = {
  median: number;
  lower: number;
  upper: number;
  sampleCount: number;
  dates: string[];
};
export type GmvAnomalyAssessment = {
  method: typeof GMV_ANOMALY_METHOD;
  platform: DashboardPlatform;
  period: string;
  status: 'anomaly' | 'base_effect' | 'normal' | 'inconclusive';
  reason:
    | 'confirmed'
    | 'high_base_return'
    | 'low_base_return'
    | 'baseline_conflict'
    | 'within_range'
    | 'insufficient_history'
    | 'missing_comparison';
  current: number | null;
  day: GmvAnomalyComparison | null;
  week: GmvAnomalyComparison | null;
  reference: GmvWeekdayReference | null;
};
export function anomalyAssessmentText(a: GmvAnomalyAssessment) {
  return {
    confirmed: '多基线确认异常',
    high_base_return: '前日基数偏高，当日回落未确认异常下降',
    low_base_return: '前日基数偏低，当日回升未确认异常上涨',
    baseline_conflict: '单项比较超阈值，多基线未确认异常',
    within_range: '未确认异常',
    insufficient_history: '历史监测样本不足，暂不能判断',
    missing_comparison: '比较日数据缺失，暂不能判断',
  }[a.reason];
}
