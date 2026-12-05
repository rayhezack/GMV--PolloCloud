import { useId, useRef, useState, type CSSProperties } from 'react';
import { ChartCard } from '@/components/ui/chart-card';
import { releaseStyles, useChartEntrance } from '@/hooks/use-chart-motion';
import { money, rate } from '@shared/format';
import { cn } from '@/lib/utils';
import './budget-chart.css';

export type BudgetSegment = { id: string; label: string; amount: number; color: string };
type BudgetChartProps = {
  title: string;
  date: string;
  total: number;
  segments: BudgetSegment[];
  className?: string;
};

/**
 * Adapted from mebius charts-budget (Budget Chart, Figma 1473:76306).
 * Retains ChartCard, the 35-column/two-cell meter, anime.js entrance and inspection.
 * The budget/limit meter is a categorical composition strip: exact segment widths,
 * no spending limit, sample figures, budget advice or decorative empty remainder.
 */
export function BudgetChart({ title, date, total, segments, className }: BudgetChartProps) {
  const root = useRef<HTMLDivElement>(null);
  const [inspected, setInspected] = useState<string | null>(null);
  const tooltipId = useId();
  const meterId = useId().replace(/[^a-zA-Z0-9_-]/g, '');
  const active = segments.find((segment) => segment.id === inspected);
  const stackable = total > 0 && segments.every((segment) => segment.amount >= 0);
  const activeIndex = segments.findIndex((segment) => segment.id === inspected);
  const tooltipPosition =
    stackable && active
      ? ((segments.slice(0, activeIndex).reduce((sum, segment) => sum + segment.amount, 0) + active.amount / 2) /
          total) *
        100
      : 50;
  useChartEntrance(
    root,
    (timeline) => {
      const bars = Array.from(root.current?.querySelectorAll('[data-slot="budget-chart-segment"]') ?? []);
      if (bars.length)
        timeline.add(bars, {
          opacity: { from: 0 },
          scaleX: { from: 0.6 },
          duration: 550,
          ease: 'outCubic',
          delay: (_: unknown, index: number) => index * 45,
          onComplete: releaseStyles('opacity', 'transform'),
        });
    },
    { mode: 'timeline' },
  );

  return (
    <ChartCard ref={root} className={cn('budget-composition', className)} role="region" aria-label={title}>
      <header className="budget-composition-header">
        <div>
          <h2>{title}</h2>
          <time dateTime={date}>{date.slice(5).replace('-', '/')}</time>
        </div>
      </header>
      <div className="budget-composition-plot">
        <svg
          className="budget-composition-meter"
          viewBox="0 0 700 28"
          preserveAspectRatio="none"
          aria-label="付费类型金额占比"
          role="group"
          onPointerLeave={() => setInspected(null)}
        >
          <defs>
            <pattern id={`budget-cells-${meterId}`} width="20" height="16" patternUnits="userSpaceOnUse">
              <rect width="16" height="12" rx="3" fill="white" />
            </pattern>
            <mask id={`budget-mask-${meterId}`}>
              <rect width="700" height="28" fill={`url(#budget-cells-${meterId})`} />
            </mask>
          </defs>
          <g mask={`url(#budget-mask-${meterId})`}>
            {stackable &&
              segments.map((segment, index) => (
                <rect
                  key={segment.id}
                  data-slot="budget-chart-segment"
                  data-active={active ? segment.id === active.id : undefined}
                  x={(segments.slice(0, index).reduce((sum, item) => sum + item.amount, 0) / total) * 700}
                  width={(segment.amount / total) * 700}
                  height="28"
                  style={{ '--segment-color': segment.color } as CSSProperties}
                  onPointerEnter={() => setInspected(segment.id)}
                />
              ))}
          </g>
        </svg>
        {active && (
          <div
            id={tooltipId}
            role="tooltip"
            className="budget-composition-tooltip"
            style={{ left: `clamp(80px, ${tooltipPosition}%, calc(100% - 80px))` }}
          >
            <span>{active.label}</span>
            <div>
              <strong>{money(active.amount)}</strong>
              <span>{total > 0 ? rate(active.amount / total) : '—'}</span>
            </div>
          </div>
        )}
      </div>
      {!stackable && (
        <p className="budget-composition-empty">{total === 0 ? '当日 GMV 为零' : '包含负向金额，悬浮图例查看构成'}</p>
      )}
      <ul className="budget-composition-legend" onPointerLeave={() => setInspected(null)}>
        {segments.map((segment, index) => {
          const showShare = stackable && total > 0 && index < 3 && segment.id !== '未分类差额';
          return (
            <li key={segment.id}>
              <button
                type="button"
                data-active={active?.id === segment.id || undefined}
                aria-label={`${segment.label}，${money(segment.amount)}，占比${total > 0 ? rate(segment.amount / total) : '不可计算'}`}
                aria-describedby={active?.id === segment.id ? tooltipId : undefined}
                onPointerEnter={() => setInspected(segment.id)}
                onFocus={() => setInspected(segment.id)}
                onBlur={() => setInspected(null)}
                onClick={() => setInspected(segment.id)}
                onKeyDown={(event) => {
                  if (event.key === 'Escape') {
                    event.preventDefault();
                    setInspected(null);
                  }
                }}
              >
                <i style={{ background: segment.color }} aria-hidden="true" />
                <span>{segment.label}</span>
                {showShare && (
                  <small className="budget-legend-share">{Math.round((segment.amount / total) * 100)}%</small>
                )}
              </button>
            </li>
          );
        })}
      </ul>
    </ChartCard>
  );
}
