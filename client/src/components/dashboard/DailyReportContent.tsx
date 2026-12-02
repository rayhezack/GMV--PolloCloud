import { Suspense, useMemo, useState } from 'react';
import { ErrorBoundary } from 'react-error-boundary';
import { lazyModule } from '@/lib/lazy-module';
import { Button } from '@/components/ui/button';
import type { DailyDiagnosisReport } from '@shared/api.interface';

export default function DailyReportContent({ report, mode }: { report: DailyDiagnosisReport; mode: 'day' | 'week' }) {
  const [attempt, setAttempt] = useState(0);
  // React.lazy caches rejected promises. Retrying needs a new lazy instance.
  const Reader = useMemo(() => lazyModule(() => import('./DailyReportReader')), [attempt]);
  return (
    <ErrorBoundary
      resetKeys={[attempt, report.runId]}
      fallbackRender={() => (
        <div className="daily-report-state" role="alert">
          <p>报告暂时无法打开，请检查网络后重试。</p>
          <Button variant="ghost" size="sm" onClick={() => setAttempt((value) => value + 1)}>
            重试打开
          </Button>
          <Button variant="ghost" size="sm" onClick={() => window.location.reload()}>
            重新加载页面
          </Button>
        </div>
      )}
    >
      <Suspense
        fallback={
          <p role="status" className="daily-muted">
            正在打开报告…
          </p>
        }
      >
        <Reader report={report} mode={mode} />
      </Suspense>
    </ErrorBoundary>
  );
}
