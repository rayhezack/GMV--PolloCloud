import type { DailyDiagnosisStatus, DashboardGmvAnomalyResponse, DashboardPlatform } from '../shared/api.interface';
import { GMV_ANOMALY_METHOD } from '../shared/gmv-anomaly.ts';
import type { DailySignal } from './daily-diagnosis';
export type CurrentDailyDetection = Pick<
  DashboardGmvAnomalyResponse,
  'method' | 'latestDay' | 'alerts' | 'monitoredPlatforms'
>;
export function currentDiagnosisSignals(alerts: DailySignal[], platform: DashboardPlatform, period: string) {
  const signals = alerts.filter((s) => s.period === period && s.metric === 'totalGmv');
  const own = signals.filter((s) => s.platform === platform);
  if (own.length || platform !== 'all') return own;
  const clients = signals.filter((s) => s.platform !== 'all');
  const anchor = clients.find((s) => s.window === 'week') ?? clients[0];
  return clients.filter((s) => s.platform === anchor?.platform);
}
export function sameDiagnosisPolicy(saved: DailySignal[], current: DailySignal[]) {
  const key = (s: DailySignal) =>
    `${s.platform}:${s.metric}:${s.period}:${s.baselinePeriod}:${s.window}:${s.direction}`;
  return (
    saved.length > 0 &&
    saved.length === current.length &&
    saved.every(
      (s) =>
        s.validation?.method === GMV_ANOMALY_METHOD &&
        s.validation.status === 'anomaly' &&
        current.some((c) => key(c) === key(s)),
    )
  );
}
/** Keep report history in storage, but never publish obsolete conclusions as current diagnoses. */
export function reconcileDailyDiagnosis(
  status: DailyDiagnosisStatus,
  saved: DailySignal[],
  detection: CurrentDailyDetection,
): DailyDiagnosisStatus {
  const selected = currentDiagnosisSignals(detection.alerts, status.platform, status.period);
  const waiting =
    detection.latestDay !== status.period ||
    (!selected.length && !detection.monitoredPlatforms?.includes(status.platform));
  if (waiting || !selected.length || !sameDiagnosisPolicy(saved, selected))
    return {
      ...status,
      report: undefined,
      task: undefined,
      status: waiting ? 'waiting' : !selected.length ? (status.report ? 'clear' : 'normal') : 'waiting',
      error: waiting
        ? '比较数据或历史样本未就绪，暂不能判断异动'
        : selected.length
          ? '监测规则或信号已更新，历史报告不作为当前诊断；等待重新核验'
          : undefined,
    };
  return status;
}
