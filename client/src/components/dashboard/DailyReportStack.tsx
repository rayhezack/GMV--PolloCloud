import { useEffect, useRef, useState, type ReactNode } from 'react';
import { FileText, RefreshCw } from 'lucide-react';
import { getReportHistory } from '@/api/report';
import { useOutletContext } from 'react-router-dom';
import { openBackgroundTask } from '@/lib/background-task';
import { getDailyDiagnosis, regenerateDailyDiagnosis, runDailyDiagnosis } from '@/api/daily-diagnosis';
import { Button } from '@/components/ui/button';
import { Sheet, SheetContent, SheetDescription, SheetHeader, SheetTitle } from '@/components/ui/sheet';
import type { DailyDiagnosisStatus, DashboardPlatform } from '@shared/api.interface';
import { completedDailyDiagnosisScopes, pendingDailyDiagnosisTasks } from '@/lib/daily-diagnosis-scope';
import './daily-report-stack.css';

import DailyReportContent from './DailyReportContent';
const labels = { weekly: '由本周周诊断覆盖', waiting: '待诊断', queued: '已加入诊断队列', running: '正在生成诊断', success: '查看日诊断', failed: '诊断失败', clear: '异动已解除', normal: '当日未触发异动' };
const platformLabels = { all: '大盘', web: 'Web', app: 'App' };
const platformOrder: DashboardPlatform[] = ['all', 'web', 'app'];

export default function DailyReportStack({
  platform,
  platforms,
  period,
  refreshToken,
  canManage = false,
  mode = 'day',
  headerAction,
}: {
  platform: DashboardPlatform;
  platforms: DashboardPlatform[];
  period: string;
  refreshToken: number;
  canManage?: boolean;
  mode?: 'day' | 'week';
  headerAction?: ReactNode;
}) {
  const { trackDaily, dailyJobs = [] } = useOutletContext<{ trackDaily: (job: DailyDiagnosisStatus) => void; dailyJobs?: DailyDiagnosisStatus[] }>();
  const weekly = mode === 'week';
  const title = weekly ? '周诊断' : '日诊断';
  const dayOfWeek = new Date(`${period}T00:00:00Z`).getUTCDay();
  const weekEnd = period ? new Date(Date.parse(period) - ((dayOfWeek + 2) % 7) * 86400000).toISOString().slice(0, 10) : '';
  const weekStart = weekEnd ? new Date(Date.parse(weekEnd) - 13 * 86400000).toISOString().slice(0, 10) : '';
  // Overall context plus the clients that actually triggered on this day.
  const scopeKey = (weekly ? ['web', 'app'] : platformOrder.filter(scope => platforms.includes(scope))).join(',');
  // A retry can start in the shared task dock after this stack stopped polling.
  // Reload the full report on lifecycle changes, not on every task heartbeat.
  const taskStateKey = weekly ? '' : dailyJobs.filter(job => job.period === period && platforms.includes(job.platform))
    .map(job => `${job.platform}:${job.task?.runId || ''}:${job.status}`).sort().join('|');
  const [statuses, setStatuses] = useState<Partial<Record<DashboardPlatform, DailyDiagnosisStatus>>>({});
  const [errors, setErrors] = useState<Partial<Record<DashboardPlatform, string>>>({});
  const [selected, setSelected] = useState(platform);
  const [open, setOpen] = useState(false);
  const coverRef = useRef<HTMLButtonElement>(null);
  const [submitting, setSubmitting] = useState(false);
  const [retryToken, setRetryToken] = useState(0);
  useEffect(() => {
    let active = true;
    let timer: number | undefined;
    let inFlight = false;
    const scopes = scopeKey ? scopeKey.split(',') as DashboardPlatform[] : [];
    let pending = scopes;
    const load = async () => {
      if (inFlight || !active || !period || !pending.length) return;
      if (document.hidden) return;
      inFlight = true;
      const requested = pending;
      try {
        const results = await Promise.allSettled(requested.map(async scope => {
          if (!weekly) return getDailyDiagnosis(scope, period);
          const report = await getReportHistory({ platform: scope as 'web' | 'app', periodStart: weekStart, periodEnd: weekEnd });
          return { platform: scope, period, baseline: weekStart, status: report && report.periodEnd === weekEnd && !report.degraded ? 'success' : 'normal', updatedAt: report?.generatedAt || '', report: report ? { ...report, runId: `week:${scope}:${weekEnd}` } : undefined } as DailyDiagnosisStatus;
        }));
        if (!active) return;
        const next: Partial<Record<DashboardPlatform, DailyDiagnosisStatus>> = {};
        const failures: Partial<Record<DashboardPlatform, string>> = {};
        pending = [];
        results.forEach((result, index) => {
          const scope = requested[index];
          if (result.status === 'rejected') { failures[scope] = `${title}暂不可用`; pending.push(scope); return; }
          // A saved report from another date must not enter today's stack.
          if (result.value.period !== period) { failures[scope] = '当日报告暂不可用'; return; }
          next[scope] = result.value;
          if (!weekly) trackDaily(result.value);
          failures[scope] = '';
          if (!weekly && ['waiting', 'queued', 'running'].includes(result.value.status)) pending.push(scope);
        });
        setStatuses(current => ({ ...current, ...next }));
        setErrors(current => ({ ...current, ...failures }));
      } finally {
        inFlight = false;
        if (active && pending.length) { window.clearTimeout(timer); timer = window.setTimeout(load, 15000); }
      }
    };
    const onVisible = () => { if (!document.hidden) { window.clearTimeout(timer); void load(); } };
    void load();
    document.addEventListener('visibilitychange', onVisible);
    return () => { active = false; window.clearTimeout(timer); document.removeEventListener('visibilitychange', onVisible); };
  }, [scopeKey, period, refreshToken, retryToken, weekly, weekStart, weekEnd, title, trackDaily, taskStateKey]);

  const scopes = weekly ? ['web', 'app'] as DashboardPlatform[] : platformOrder.filter(scope => platforms.includes(scope));
  const completed = (weekly ? scopes.filter(scope => statuses[scope]?.status === 'success' && statuses[scope]?.report?.periodEnd === weekEnd) : completedDailyDiagnosisScopes(scopes, statuses, period)).filter(scope => !errors[scope]);
  const currentScope = scopes.includes(selected) ? selected : scopes.includes(platform) ? platform : scopes[0] ?? platform;
  const status = statuses[currentScope];
  const error = errors[currentScope] || '';
  const report = status?.report?.periodEnd === (weekly ? weekEnd : period) ? status.report : undefined;
  const outdated = Boolean(report && status?.status !== 'success');
  const label = error || (weekly ? report ? '查看周诊断' : '本周暂无已完成报告' : status ? labels[status.status] : scopes.length ? '读取日诊断…' : '当日未触发诊断');
  const papers = [...completed].sort((a, b) => Number(a === platform) - Number(b === platform));
  const regenerate = async (scope = currentScope) => {
    const source = statuses[scope];
    if (!source?.period || submitting) return;
    setSubmitting(true);
    try {
      const queued = await regenerateDailyDiagnosis(scope, source.period);
      setStatuses(current => ({ ...current, [scope]: queued }));
      trackDaily(queued);
      if (queued.task) openBackgroundTask(queued.task.runId);
      setErrors(current => ({ ...current, [scope]: '' }));
      setRetryToken(value => value + 1);
      // Submission ends here. The existing task monitor polls persisted progress;
      // keeping the dispatch response open is never the button's loading state.
      void runDailyDiagnosis(scope, source.period, queued.task?.runId).then(next => {
        setStatuses(current => ({ ...current, [scope]: next }));
        trackDaily(next);
        setRetryToken(value => value + 1);
      }).catch(() => { setRetryToken(value => value + 1); });
    } catch (cause) { setErrors(current => ({ ...current, [scope]: cause instanceof Error ? cause.message : '提交失败' })); }
    finally { setSubmitting(false); }
  };
  const reportDate = weekly ? weekEnd : period;
  const shortReportDate = reportDate ? reportDate.slice(5).replace('-', '/') : '';
  const summaryText = papers.length ? `${papers.length} 份报告 · 点击阅读` : label;
  const { items: pendingTasks, sharedNote } =
    !weekly && canManage ? pendingDailyDiagnosisTasks(scopes, statuses, errors) : { items: [], sharedNote: '' };
  return (
    <Sheet open={open} onOpenChange={setOpen}>
      <div className="home-report-card">
        <div className="home-report-header">
          <button
            ref={coverRef}
            type="button"
            className="home-report-open"
            aria-label={`${title} ${shortReportDate}，${summaryText}`}
            onClick={() => {
              if (papers.length) setSelected(papers.at(-1)!);
              setOpen(true);
            }}
          >
            <span className="home-report-icon" aria-hidden="true">
              <FileText size={15} />
            </span>
            <span className="home-report-copy">
              <span className="home-report-heading">
                <strong>{title}</strong>
                {shortReportDate && <time dateTime={reportDate}>{shortReportDate}</time>}
              </span>
              <small>{summaryText}</small>
            </span>
          </button>
          {headerAction}
        </div>
        {pendingTasks.length > 0 && (
          <div className="daily-report-tasks">
            {pendingTasks.map(({ scope, item, message }) => (
              <div key={scope} className="daily-report-task-item">
                <div className="daily-report-task-row">
                  <span className="daily-report-task-status">
                    {platformLabels[scope]} · {labels[item.status]}
                  </span>
                  <div className="daily-report-task-actions">
                    {item.task && (
                      <button
                        type="button"
                        onClick={() => {
                          trackDaily(item);
                          openBackgroundTask(item.task!.runId);
                        }}
                      >
                        查看进度
                      </button>
                    )}
                    {['failed', 'waiting', 'weekly'].includes(item.status) && (
                      <button type="button" disabled={submitting} onClick={() => void regenerate(scope)}>
                        {submitting ? '提交中' : item.status === 'failed' ? '重试' : '手动诊断'}
                      </button>
                    )}
                  </div>
                </div>
                {!sharedNote && message && (
                  <p className="daily-report-task-note" role="alert">
                    {message}
                  </p>
                )}
              </div>
            ))}
            {sharedNote && (
              <p className="daily-report-task-note daily-report-task-note-shared" role="alert">
                {sharedNote}
              </p>
            )}
          </div>
        )}
      </div>
    <SheetContent className="daily-report-sheet" side="right" onCloseAutoFocus={event => { event.preventDefault(); coverRef.current?.focus(); }}>
      <SheetHeader>
        <SheetTitle>{platformLabels[currentScope]} · {title}</SheetTitle>
        <SheetDescription>{(weekly ? weekEnd : period) || '最新完整日'}{report ? ` · 对比 ${report.periodStart}` : ''}{outdated ? ' · 历史版本' : ''}</SheetDescription>
        {scopes.length > 1 && <div className="daily-report-switch" role="group" aria-label="切换诊断报告">{scopes.map(scope => <button type="button" key={scope} aria-pressed={scope === currentScope} onClick={() => setSelected(scope)}>{platformLabels[scope]}</button>)}</div>}
      </SheetHeader>
      <div className="daily-report-sheet-body">
        {(error || !report || outdated) && <div className="daily-report-state" role="status"><strong>{label}</strong>{status?.task && !weekly && <Button variant="ghost" size="sm" onClick={() => { setOpen(false); trackDaily(status); openBackgroundTask(status.task!.runId); }}>查看任务进度</Button>}{status?.error && <p>{status.error}</p>}{error && <Button variant="ghost" size="sm" onClick={() => setRetryToken(value => value + 1)}>重新读取</Button>}</div>}
        {report && open && <DailyReportContent report={report} mode={mode} />}
      </div>
      {!weekly && canManage && status && ['failed', 'success'].includes(status.status) && <div className="daily-report-sheet-footer"><Button variant="ghost" size="sm" disabled={submitting} onClick={() => void regenerate()}><RefreshCw size={14} />{submitting ? '提交中…' : status.status === 'failed' ? '重试诊断' : '重新生成'}</Button></div>}
    </SheetContent>
  </Sheet>
  );
}
