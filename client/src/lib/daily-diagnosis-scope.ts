import type { DashboardGmvAnomalyResponse, DashboardPlatform, DailyDiagnosisStatus } from '@shared/api.interface';

const order: DashboardPlatform[] = ['all', 'web', 'app'];

export function dailyDiagnosisScopes(alerts: DashboardGmvAnomalyResponse['alerts'], period: string): DashboardPlatform[] {
  const triggered = alerts.filter(alert => alert.period === period && alert.metric === 'totalGmv');
  return triggered.length ? order.filter(scope => scope === 'all' || triggered.some(alert => alert.platform === scope)) : [];
}

export function completedDailyDiagnosisScopes(scopes: DashboardPlatform[], statuses: Partial<Record<DashboardPlatform, DailyDiagnosisStatus>>, period: string): DashboardPlatform[] {
  return scopes.filter(scope => statuses[scope]?.period === period && statuses[scope]?.status === 'success' && statuses[scope]?.report?.periodEnd === period);
}

export type PendingDailyDiagnosisTask = {
  scope: DashboardPlatform;
  item: DailyDiagnosisStatus;
  message: string;
};

export function pendingDailyDiagnosisTasks(
  scopes: DashboardPlatform[],
  statuses: Partial<Record<DashboardPlatform, DailyDiagnosisStatus>>,
  errors: Partial<Record<DashboardPlatform, string>>,
): { items: PendingDailyDiagnosisTask[]; sharedNote: string } {
  const items: PendingDailyDiagnosisTask[] = [];
  for (const scope of scopes) {
    const item = statuses[scope];
    if (!item || item.status === 'success') continue;
    items.push({ scope, item, message: (errors[scope] || item.error || '').trim() });
  }
  const messages = items.map((entry) => entry.message).filter(Boolean);
  const sharedNote =
    items.length > 1 && messages.length === items.length && new Set(messages).size === 1 ? messages[0] : '';
  return { items, sharedNote };
}
