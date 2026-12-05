import { changePct } from '@shared/format';
import type { GmvAnomalyAssessment } from '@shared/gmv-anomaly';
import type { ReactNode } from 'react';
import type { DashboardGmvAnomalyResponse } from '@shared/api.interface';

type Alert = DashboardGmvAnomalyResponse['alerts'][number];

export type HomeProcessState = {
  alerts: Alert[];
  available: boolean;
  loading: boolean;
  onDetails: () => void;
  signalCount: number;
  hasDownSignal: boolean;
  assessment?: GmvAnomalyAssessment;
};

export function HomeSignals({
  signals,
  loading,
  monitorAvailable,
  onDetails,
  renderProcess,
  primarySignal,
  diagnosis,
  assessment,
}: {
  diagnosis?: ReactNode;
  assessment?: GmvAnomalyAssessment;
  latestDate: string;
  signals: Alert[];
  loading: boolean;
  monitorAvailable: boolean;
  onDetails: () => void;
  anomalyHref: (alert: Alert) => string;
  primarySignal?: Alert;
  renderProcess?: (state: HomeProcessState) => ReactNode;
}) {
  const hasSignal = signals.length > 0;
  const isDown = primarySignal?.direction === 'down';
  const weekChange = primarySignal?.change ?? assessment?.week?.change ?? null;
  const monitorStatus = hasSignal
    ? isDown
      ? '确认异常回落'
      : '确认异常上涨'
    : '多基线正常区间';

  return (
    <section className="daily-bento daily-bento-anomaly" aria-label="归因与异动核验">
      <div className="home-signals-body">
        {renderProcess?.({
          alerts: primarySignal ? [primarySignal] : [],
          available: monitorAvailable,
          loading,
          onDetails,
          signalCount: signals.length,
          hasDownSignal: signals.some((signal) => signal.direction === 'down'),
          assessment,
        })}
      </div>
      {!loading && monitorAvailable && (
        <div
          className="home-monitor-strip"
          data-tone={hasSignal ? (isDown ? 'negative' : 'accent') : 'neutral'}
        >
          <div className="home-monitor-copy">
            <span className="home-monitor-dot" aria-hidden="true" />
            <strong>{monitorStatus}</strong>
            {weekChange != null && (
              <span className="home-monitor-delta">
                {primarySignal?.window === 'day' ? '较前一日' : '较上周同日'} {changePct(weekChange)}
              </span>
            )}
          </div>
          <button type="button" className="home-monitor-link" onClick={onDetails}>
            核验依据 ↗
          </button>
        </div>
      )}
      {diagnosis}
    </section>
  );
}
