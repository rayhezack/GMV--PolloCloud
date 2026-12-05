import { Skeleton } from '@astryxdesign/core/Skeleton';
import { Badge } from '@astryxdesign/core/Badge';
import { Button } from '@astryxdesign/core/Button';
import { PulseBotGlyph } from '../v62/PulseCompanion';

/** <PanelState state="loading"/>; <PanelState state="partial" days={5}/> */
export function PanelState({
  state,
  reason,
  onRetry,
  days,
}: {
  state: 'loading' | 'empty' | 'partial' | 'error';
  reason?: string;
  onRetry?: () => void;
  days?: number;
}) {
  if (state === 'partial') return <Badge variant="warning" label={`不完整周 ${days ?? '—'}/7 天`} />;
  if (state === 'loading')
    return (
      <div className="sys-panel-loading" role="status" aria-label="正在读取数据">
        <div className="sys-panel-skeleton" aria-hidden="true">
          <Skeleton width="40%" height={16} />
          <Skeleton width="100%" height={48} />
          <Skeleton width="70%" height={16} />
        </div>
      </div>
    );
  const isError = state === 'error';
  return (
    <div className="sys-panel-state" data-state={state} role={isError ? 'alert' : 'status'}>
      <div className="sys-empty-card" data-tone={isError ? 'error' : 'empty'}>
        <span className="sys-empty-glyph" aria-hidden="true">
          <PulseBotGlyph
            specialist={isError ? 'drop' : 'cloud'}
            mood={isError ? 'care' : 'happy'}
            className="sys-empty-bot-svg"
          />
        </span>
        <strong className="sys-empty-title">{reason ?? (isError ? '数据读取失败' : '该日期无数据')}</strong>
        {isError && onRetry && (
          <div className="sys-empty-actions">
            <Button label="重试" variant="secondary" onClick={onRetry} />
          </div>
        )}
      </div>
    </div>
  );
}
