import { useEffect, useRef, useState } from 'react';
import { ChevronDown } from 'lucide-react';
import type { ProductAction } from '@shared/product-actions';
import './product-action-stack.css';

/** Clean borderless editorial timeline with inline accordion details. */
export function ProductActionStack({
  actions,
  date,
  showPlatformTag = true,
}: {
  actions: ProductAction[];
  date: string;
  showPlatformTag?: boolean;
}) {
  const [openId, setOpenId] = useState<string | null>(null);
  const [hasMoreBelow, setHasMoreBelow] = useState(false);
  const viewportRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    setOpenId(null);
  }, [date]);

  useEffect(() => {
    const el = viewportRef.current;
    if (!el) return;
    const syncFade = () => {
      setHasMoreBelow(el.scrollHeight - el.clientHeight - el.scrollTop > 8);
    };
    syncFade();
    el.addEventListener('scroll', syncFade, { passive: true });
    return () => el.removeEventListener('scroll', syncFade);
  }, [actions, openId]);

  return (
    <div className="product-action-stack">
      <div className="product-action-viewport-wrap" data-fade={hasMoreBelow || undefined}>
        <div ref={viewportRef} className="product-action-viewport" role="region" aria-label="产品动作列表">
          <div className="product-action-timeline">
            {actions.map((action) => {
              const expanded = openId === action.id;
              return (
                <div key={action.id} className="product-action-item" data-open={expanded || undefined}>
                  <span className="product-action-dot" aria-hidden="true" />
                  <button
                    type="button"
                    className="product-action-trigger"
                    aria-expanded={expanded}
                    aria-controls={`action-detail-${action.id}`}
                    onClick={() => setOpenId(expanded ? null : action.id)}
                  >
                    <strong className="product-action-title" title={action.title}>
                      {action.title}
                    </strong>
                    <span className="product-action-aside">
                      {showPlatformTag && action.platform && (
                        <span className="product-action-tag">{action.platform}</span>
                      )}
                      <ChevronDown size={14} className="product-action-chev" aria-hidden="true" />
                    </span>
                  </button>
                  <div id={`action-detail-${action.id}`} className="product-action-body" hidden={!expanded}>
                    {action.version && <span className="product-action-version">{action.version}</span>}
                    <p>{action.description || '暂无补充说明'}</p>
                  </div>
                </div>
              );
            })}
          </div>
        </div>
      </div>
      <div className="product-action-footer">
        <span>共 {actions.length} 条记录</span>
      </div>
    </div>
  );
}
