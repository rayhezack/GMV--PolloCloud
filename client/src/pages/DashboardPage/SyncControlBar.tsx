import { openBackgroundTask } from '@/lib/background-task';
import { useCallback, useEffect, useRef, useState } from 'react';
import { useOutletContext } from 'react-router-dom';
import { Loader2, LockKeyhole, RefreshCw, ShieldCheck } from 'lucide-react';
import {
  Dialog,
  DialogClose,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
  DialogTrigger,
} from '@client/src/components/ui/dialog';
import {
  AlertDialog,
  AlertDialogAction,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
} from '@client/src/components/ui/alert-dialog';
import DashboardDatePicker from '@/components/dashboard/DashboardDatePicker';
import { Selector } from '@astryxdesign/core/Selector';
import { Badge } from '@client/src/components/ui/badge';
import { usePollocloudUser } from '@/hooks/use-pollocloud-user';
import { canManagePollocloudApp } from '@/lib/pollocloud';
import { Button } from '@client/src/components/ui/button';
import {
  createSyncRun,
  getLatestDaySyncPlan,
  getLatestSyncRun,
  pauseSyncRun,
  resumeSyncRun,
  cancelSyncRun,
} from '@client/src/api/sync';
import type {
  LatestDaySyncPlan,
  SyncDataset,
  SyncRunResponse,
  SyncRunStatus,
  WorkbookSheet,
} from '@shared/api.interface';

const DATASET_LABELS: Record<SyncDataset, string> = {
  pay_type: '付费类型',
  chain: '支付链路',
  creative: '创作积极性',
  renewal: '自动续订',
  creation_chain: '创作链路',
  ads: '付费广告',
};

const POLL_INTERVAL_MS = 2000;
const SYNC_SURFACE_CLASS = 'data-sync-panel';
const SYNC_PILL_CLASS = 'v62-button';

const SHEET_LABELS: Record<WorkbookSheet, string> = {
  run_log: '运行日志',
  pay_type_daily: '付费类型日表',
  pay_type_weekly: '付费类型周表',
  chain_daily: '支付链路日表',
  chain_weekly: '支付链路周表',
  creative_daily: '创作积极性日表',
  creative_weekly: '创作积极性周表',
  renewal_daily: '自动续订日表',
  latest_report: '最新诊断报告',
  report_history: '历史诊断报告',
  product_actions: '产品动作明细',
  report_generation_jobs: '报告生成任务',
};

function statusFromResponse(response: SyncRunResponse): SyncRunStatus {
  return {
    runId: response.runId,
    trigger: response.trigger,
    datasets: response.datasets,
    status: response.status,
    stage: ['running', 'queued', 'pausing', 'paused'].includes(response.status) ? 'pull' : 'write',
    startDate: response.startDate,
    endDate: response.endDate,
    platforms: response.platforms,
    rowsSynced: response.rowsSynced,
    errorMessage: response.errorMessage,
    startedAt: new Date().toISOString(),
    finishedAt: ['running', 'queued', 'pausing', 'paused'].includes(response.status)
      ? undefined
      : new Date().toISOString(),
    skipped: response.skipped,
  };
}

function getErrorMessage(error: unknown): string {
  if (error && typeof error === 'object') {
    const response = (error as { response?: { data?: unknown } }).response;
    const responseMessage = readErrorResponseMessage(response?.data);
    if (responseMessage) return responseMessage;
  }
  return error instanceof Error ? error.message : String(error);
}

function readErrorResponseMessage(data: unknown): string {
  if (!data || typeof data !== 'object') return '';
  const body = data as {
    error?: { message?: unknown };
    message?: unknown;
  };
  if (typeof body.message === 'string') return body.message;
  if (Array.isArray(body.message)) return body.message.join('；');
  if (typeof body.error?.message === 'string') return body.error.message;
  return '';
}

const SyncControlBar = ({ onSyncSettled }: { onSyncSettled?: () => void }) => {
  const { trackSync } = useOutletContext<{ trackSync: (job: SyncRunStatus) => void }>();
  const { user, loading: accessLoading } = usePollocloudUser();
  const [mode, setMode] = useState<'latest_day' | 'date_range'>('latest_day');
  const yesterday = new Date(Date.now() + 8 * 3600000 - 86400000).toISOString().slice(0, 10);
  const [rangeValid, setRangeValid] = useState(true);
  const [date, setDate] = useState(yesterday);
  const [dataset, setDataset] = useState<SyncDataset>('pay_type');
  const [syncing, setSyncing] = useState(false);
  const [controlling, setControlling] = useState(false);
  const [status, setStatus] = useState<SyncRunStatus | null>(null);
  const [plan, setPlan] = useState<LatestDaySyncPlan | null>(null);
  const [planLoading, setPlanLoading] = useState(true);
  const [errorMsg, setErrorMsg] = useState('');
  const [cancelConfirmOpen, setCancelConfirmOpen] = useState(false);
  const pollRef = useRef<ReturnType<typeof setInterval> | null>(null);

  const stopPolling = useCallback(() => {
    if (pollRef.current) {
      clearInterval(pollRef.current);
      pollRef.current = null;
    }
  }, []);

  const refreshPlan = useCallback(async () => {
    setPlanLoading(true);
    try {
      const nextPlan = await getLatestDaySyncPlan();
      setPlan(nextPlan);
      setErrorMsg('');
    } catch (error) {
      setPlan(null);
      setErrorMsg(error instanceof Error ? error.message : '同步计划检查失败');
    } finally {
      setPlanLoading(false);
    }
  }, []);

  const startPolling = useCallback(() => {
    stopPolling();
    pollRef.current = setInterval(() => {
      getLatestSyncRun()
        .then((latest: SyncRunStatus | null) => {
          if (latest) {
            setStatus(latest);
            trackSync(latest);
          }
          if (latest && !['running', 'queued', 'pausing'].includes(latest.status)) {
            stopPolling();
            setSyncing(false);
            void refreshPlan();
            onSyncSettled?.();
          }
        })
        .catch(() => undefined);
    }, POLL_INTERVAL_MS);
  }, [onSyncSettled, refreshPlan, stopPolling, trackSync]);

  useEffect(() => {
    let cancelled = false;
    Promise.allSettled([getLatestSyncRun(), getLatestDaySyncPlan()])
      .then(([latestResult, planResult]) => {
        if (cancelled) return;
        if (latestResult.status === 'fulfilled' && latestResult.value) {
          setStatus(latestResult.value);
          trackSync(latestResult.value);
          if (['running', 'queued', 'pausing'].includes(latestResult.value.status)) {
            setSyncing(true);
            startPolling();
          }
        }
        if (planResult.status === 'fulfilled') {
          setPlan(planResult.value);
        } else {
          setErrorMsg(planResult.reason instanceof Error ? planResult.reason.message : '同步计划检查失败');
        }
      })
      .finally(() => {
        if (!cancelled) setPlanLoading(false);
      });
    return () => {
      cancelled = true;
      stopPolling();
    };
  }, [startPolling, stopPolling, trackSync]);

  const handleSync = useCallback(async () => {
    if (syncing || (mode === 'date_range' ? !rangeValid : !plan?.canSync) || accessLoading) return;
    if (!canManagePollocloudApp(user)) return;
    setSyncing(true);
    setErrorMsg('');
    setStatus(null);
    let startedAsync = false;
    try {
      const response = await createSyncRun({
        mode,
        ...(mode === 'date_range' ? { startDate: date, endDate: date, datasets: [dataset] } : {}),
        platforms: plan?.platforms ?? ['all', 'web', 'app'],
      });
      if (['running', 'queued', 'pausing'].includes(response.status)) {
        startedAsync = true;
        const latest = await getLatestSyncRun().catch(() => null);
        const started = latest?.runId === response.runId ? latest : statusFromResponse(response);
        setStatus(started);
        trackSync(started);
        startPolling();
        return;
      }
      stopPolling();
      const latest = await getLatestSyncRun().catch(() => null);
      const finalStatus: SyncRunStatus =
        latest && latest.runId === response.runId ? latest : statusFromResponse(response);
      setStatus(finalStatus);
      trackSync(finalStatus);
      await refreshPlan();
      if (!response.skipped && response.status !== 'success') {
        setErrorMsg(response.errorMessage ?? '同步失败，请稍后重试');
      }
    } catch (error) {
      stopPolling();
      const message = getErrorMessage(error);
      setErrorMsg(message);
    } finally {
      if (!startedAsync) {
        setSyncing(false);
        onSyncSettled?.();
      }
    }
  }, [
    user,
    accessLoading,
    onSyncSettled,
    plan,
    mode,
    date,
    dataset,
    rangeValid,
    refreshPlan,
    startPolling,
    stopPolling,
    syncing,
    trackSync,
  ]);

  const controlSync = async () => {
    if (!status || controlling) return;
    setControlling(true);
    setErrorMsg('');
    try {
      const next = status.status === 'paused' ? await resumeSyncRun(status.runId) : await pauseSyncRun(status.runId);
      setStatus(next);
      trackSync(next);
      setSyncing(['queued', 'running', 'pausing'].includes(next.status));
      if (next.status === 'paused') stopPolling();
      else startPolling();
    } catch (error) {
      setErrorMsg(getErrorMessage(error));
    } finally {
      setControlling(false);
    }
  };

  const cancelSync = async () => {
    if (!status || controlling) return;
    setCancelConfirmOpen(false);
    setControlling(true);
    setErrorMsg('');
    try {
      const next = await cancelSyncRun(status.runId);
      setStatus(next);
      trackSync(next);
      setSyncing(false);
      stopPolling();
      await refreshPlan();
    } catch (error) {
      setErrorMsg(getErrorMessage(error));
    } finally {
      setControlling(false);
    }
  };

  const running =
    syncing || ['queued', 'running', 'pausing', 'paused'].includes(status?.status ?? '') || Boolean(plan?.running);
  const isAdmin = canManagePollocloudApp(user);
  const canSync =
    isAdmin &&
    (mode === 'date_range' ? rangeValid : Boolean(plan?.canSync)) &&
    !running &&
    !accessLoading &&
    (mode === 'date_range' || !planLoading);
  const planStatusLabel =
    mode === 'date_range'
      ? '覆盖已有 · 补齐缺失'
      : planLoading
        ? '检查中'
        : plan?.alreadySynced
          ? '基础数据已更新'
          : plan
            ? `待补 ${plan.missingItems.length} 项`
            : '检查失败';
  const planStatusTone =
    mode === 'date_range'
      ? 'neutral'
      : planLoading
        ? 'neutral'
        : plan?.alreadySynced
          ? 'positive'
          : plan
            ? 'warning'
            : 'error';

  return (
    <section data-ai-section-type="card-stat" className={SYNC_SURFACE_CLASS} aria-label="数据同步控制">
      <div className="sync-control-row">
        <div className="sync-control-fields">
          <div className="sync-field">
            <span className="sync-field-label">同步模式</span>
            <Selector
              label="同步模式"
              isLabelHidden
              variant="ghost"
              size="sm"
              value={mode}
              onChange={(value) => setMode(value as 'latest_day' | 'date_range')}
              isDisabled={running}
              options={[
                { value: 'latest_day', label: '最新可用日期' },
                { value: 'date_range', label: '指定日期回刷' },
              ]}
            />
          </div>
          <div className="sync-field">
            <span className="sync-field-label">{mode === 'date_range' ? '回刷日期' : '同步日期'}</span>
            {mode === 'date_range' ? (
              <div className={running ? 'pointer-events-none opacity-50' : ''}>
                <DashboardDatePicker
                  date={date}
                  onDateChange={setDate}
                  onValidityChange={setRangeValid}
                  isDisabled={running}
                  maxDate={yesterday}
                />
              </div>
            ) : (
              <div className="sync-date-value">
                {plan ? (plan.startDate === plan.endDate ? plan.endDate : `${plan.startDate} – ${plan.endDate}`) : '—'}
              </div>
            )}
          </div>
          {mode === 'date_range' && (
            <div className="sync-field">
              <span className="sync-field-label">回刷数据集</span>
              <Selector
                label="回刷数据集"
                isLabelHidden
                variant="ghost"
                size="sm"
                value={dataset}
                onChange={(value) => setDataset(value as SyncDataset)}
                isDisabled={running}
                options={Object.entries(DATASET_LABELS).map(([value, label]) => ({ value, label }))}
              />
            </div>
          )}
          <div className="sync-field">
            <span className="sync-field-label">更新预检</span>
            <span className="sync-status-pill" data-tone={planStatusTone}>
              <i aria-hidden="true" />
              {planStatusLabel}
            </span>
          </div>
        </div>
        <div className="sync-control-actions">
          <button
            type="button"
            className={SYNC_PILL_CLASS}
            disabled={running || planLoading}
            onClick={() => {
              void refreshPlan();
            }}
          >
            <RefreshCw className={`size-3.5 ${planLoading ? 'animate-spin' : ''}`} aria-hidden="true" />
            检查
          </button>
          {isAdmin && status && (
            <button
              type="button"
              className={SYNC_PILL_CLASS}
              onClick={() => {
                trackSync(status);
                openBackgroundTask(status.runId);
              }}
            >
              查看任务
            </button>
          )}
          {isAdmin && status && ['queued', 'running', 'pausing', 'paused'].includes(status.status) ? (
            <div className="sync-running-actions">
              <button
                type="button"
                className={SYNC_PILL_CLASS}
                disabled={controlling || status.status === 'pausing'}
                onClick={() => void controlSync()}
              >
                {status.status === 'pausing'
                  ? '正在暂停…'
                  : controlling
                    ? '处理中…'
                    : status.status === 'paused'
                      ? '继续同步'
                      : '暂停同步'}
              </button>
              <button
                type="button"
                className="v62-button sync-cancel-button"
                disabled={controlling}
                onClick={() => setCancelConfirmOpen(true)}
              >
                取消同步
              </button>
            </div>
          ) : !isAdmin && !accessLoading ? (
            <span className="sync-readonly">
              <LockKeyhole size={14} aria-hidden="true" />
              仅管理员可同步
            </span>
          ) : (
            <Dialog>
              <DialogTrigger asChild>
                <Button
                  data-ai-section-type="button"
                  size="sm"
                  className="sync-primary-button"
                  disabled={!canSync}
                  title={isAdmin ? undefined : '仅管理员可以同步数据'}
                >
                  {running || accessLoading ? (
                    <Loader2 className="size-3.5 animate-spin" aria-hidden="true" />
                  ) : !isAdmin ? (
                    <LockKeyhole className="size-3.5" aria-hidden="true" />
                  ) : (
                    <RefreshCw className="size-3.5" aria-hidden="true" />
                  )}
                  {running
                    ? '同步中'
                    : accessLoading
                      ? '检查权限'
                      : isAdmin
                        ? mode === 'date_range'
                          ? '回刷所选日期'
                          : '同步最新日期'
                        : '仅管理员可同步'}
                </Button>
              </DialogTrigger>
              <DialogContent className="sync-confirm-dialog" showCloseButton={false}>
                <DialogHeader className="sync-confirm-header">
                  <DialogTitle>{mode === 'date_range' ? '确认回刷所选日期' : '确认拉取最新数据'}</DialogTitle>
                  <DialogDescription className="sync-confirm-description">
                    按天查询并校验后更新：已有数据覆盖、缺失数据新增。查询或校验失败时保留该日原数据。
                  </DialogDescription>
                </DialogHeader>
                <div className="sync-confirm-summary">
                  <div className="sync-confirm-meta-row">
                    <span>当前已有数据至</span>
                    <strong>{plan?.latestStoredDate ?? '暂无可用日期'}</strong>
                  </div>
                  <div className="sync-confirm-meta-row">
                    <span>本次拉取日期</span>
                    <strong>{mode === 'date_range' ? date : plan ? `${plan.startDate} ~ ${plan.endDate}` : '-'}</strong>
                  </div>
                  <div className="sync-confirm-meta-row">
                    <span>更新范围</span>
                    <strong>全部端数据</strong>
                  </div>
                  <div className="sync-confirm-updates">
                    <div className="sync-confirm-updates-label">本次待更新</div>
                    <div className="sync-confirm-tags">
                      {mode === 'date_range' ? (
                        <Badge variant="outline" className="sync-confirm-tag">
                          {DATASET_LABELS[dataset]}
                        </Badge>
                      ) : (
                        plan?.missingItems.slice(0, 8).map((item) => (
                          <Badge key={`${item.platform}-${item.sheet}`} variant="outline" className="sync-confirm-tag">
                            {item.platform} · {SHEET_LABELS[item.sheet]}
                          </Badge>
                        ))
                      )}
                      {mode !== 'date_range' && plan && plan.missingItems.length > 8 ? (
                        <Badge variant="outline" className="sync-confirm-tag">
                          +{plan.missingItems.length - 8}
                        </Badge>
                      ) : null}
                    </div>
                  </div>
                </div>
                <DialogFooter className="sync-confirm-footer">
                  <DialogClose asChild>
                    <button type="button" className="sync-confirm-cancel">
                      取消
                    </button>
                  </DialogClose>
                  <DialogClose asChild>
                    <button
                      type="button"
                      disabled={!canSync}
                      className="sync-confirm-action"
                      onClick={() => {
                        void handleSync();
                      }}
                    >
                      确认同步
                    </button>
                  </DialogClose>
                </DialogFooter>
              </DialogContent>
            </Dialog>
          )}
        </div>
      </div>
      {plan?.datasetDates && plan.datasetDates.length > 0 && (
        <div className="sync-dataset-strip" role="region" aria-label="各数据集更新日期">
          {plan.datasetDates.map((item) => {
            const missingDates =
              item.missingDates ??
              (!item.latestDate || item.latestDate < yesterday ? [item.latestDate ?? yesterday] : []);
            const missingTitle = missingDates.length
              ? `缺失 ${missingDates.slice(0, 6).join('、')}${missingDates.length > 6 ? ` 等 ${missingDates.length} 天` : ''}`
              : '已同步至最新可用日';
            return (
              <div key={item.dataset} className="sync-dataset-cell" title={missingTitle}>
                <span className="sync-dataset-name">{DATASET_LABELS[item.dataset]}</span>
                <strong className="sync-dataset-date">{item.latestDate ?? '暂无数据'}</strong>
                <span className="sync-dataset-state" data-tone={missingDates.length ? 'missing' : 'fresh'}>
                  <i aria-hidden="true" />
                  {missingDates.length ? `缺失 ${missingDates.length} 天` : '已更新'}
                </span>
              </div>
            );
          })}
        </div>
      )}
      {status?.status === 'pausing' && (
        <p className="sync-inline-note" role="status">
          当前步骤完成后暂停，已完成的数据会保留。
        </p>
      )}
      {status?.status === 'paused' && (
        <p className="sync-inline-note" role="status">
          同步已暂停，可从当前进度继续。
        </p>
      )}
      {status?.status === 'cancelled' && (
        <p className="sync-inline-note" role="status">
          同步已取消，已完成数据已保留。
        </p>
      )}
      {errorMsg && (
        <p className="sync-inline-note is-error" role="alert">
          {errorMsg}
        </p>
      )}
      <AlertDialog open={cancelConfirmOpen} onOpenChange={setCancelConfirmOpen}>
        <AlertDialogContent>
          <AlertDialogHeader>
            <AlertDialogTitle>确认取消数据同步？</AlertDialogTitle>
            <AlertDialogDescription>取消后不会继续未完成步骤，已完成的数据会保留。</AlertDialogDescription>
          </AlertDialogHeader>
          <AlertDialogFooter>
            <AlertDialogCancel disabled={controlling}>继续同步</AlertDialogCancel>
            <AlertDialogAction asChild>
              <Button type="button" variant="destructive" disabled={controlling} onClick={() => void cancelSync()}>
                确认取消
              </Button>
            </AlertDialogAction>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
    </section>
  );
};

export default SyncControlBar;
