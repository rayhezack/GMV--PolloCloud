import { useCallback, useEffect, useMemo, useRef, useState, type CSSProperties, type Ref } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { ArrowDown, ArrowUpRight, X } from 'lucide-react';
import type { DashboardGmvAnomalyResponse, DashboardPlatform, OverviewTrendPoint } from '@shared/api.interface';
import { DASHBOARD_VIEWS, chainContextHref, dashboardHref, paymentContextHref } from '@/components/dashboard/navigation';
import { WorkbenchIcon } from '@/components/icons/WorkbenchIcon';
import { Dialog, DialogContent, DialogDescription, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { shiftDay } from './trend-data';
import {
  PULSE_SQUAD,
  PULSE_SQUAD_ORDER,
  buildPulseAnswer,
  buildPulseBriefing,
  buildPulseWhispers,
  type PulseAnswer,
  type PulseAttrMode,
  type PulseCompositionItem,
  type PulseGuideAction,
  type PulseHomeMetric,
  type PulseMood,
  type PulseSpecialistId,
} from './pulse-squad';
import './pulse-companion.css';

interface PulseBotGlyphProps {
  specialist: PulseSpecialistId;
  mood?: PulseMood;
  blink?: boolean;
  wink?: boolean;
  smile?: boolean;
  eyesRef?: Ref<SVGGElement>;
  className?: string;
}

export function PulseBotGlyph({
  specialist,
  mood = 'happy',
  blink = false,
  wink = false,
  smile = false,
  eyesRef,
  className = 'pulse-bot-svg',
}: PulseBotGlyphProps) {
  const { x: ox, y: oy } = PULSE_SQUAD[specialist].eyeOffset;

  return (
    <svg
      className={className}
      viewBox="0 0 64 64"
      fill="none"
      aria-hidden="true"
      data-blink={blink || undefined}
      data-wink={wink || undefined}
    >
      {specialist === 'cloud' && (
        <g fill="var(--pulse-cloud)">
          <circle cx="24" cy="28" r="14.2" />
          <circle cx="40.5" cy="29.5" r="13.2" />
          <circle cx="15.5" cy="39.5" r="10.8" />
          <circle cx="48.5" cy="39.5" r="10.8" />
          <rect x="15" y="34" width="34" height="16.5" rx="8.2" />
        </g>
      )}
      {specialist === 'bean' && (
        <rect x="13" y="10" width="38" height="44" rx="16.5" transform="rotate(-16 32 32)" fill="var(--pulse-bean)" />
      )}
      {specialist === 'clover' && (
        <g fill="var(--pulse-clover)" transform="rotate(-14 32 32)">
          <circle cx="21.5" cy="21.5" r="13" />
          <circle cx="42.5" cy="21.5" r="13" />
          <circle cx="21.5" cy="42.5" r="13" />
          <circle cx="42.5" cy="42.5" r="13" />
          <circle cx="32" cy="32" r="13" />
        </g>
      )}
      {specialist === 'drop' && (
        <path
          d="M 32 7.5 C 34 7.5 36.5 11.5 41 17.5 C 47.5 26 53 31.8 53 40 C 53 50.8 43.8 57.5 32 57.5 C 20.2 57.5 11 50.8 11 40 C 11 31.8 16.5 26 23 17.5 C 27.5 11.5 30 7.5 32 7.5 Z"
          fill="var(--pulse-drop)"
        />
      )}
      <g ref={eyesRef}>
        {smile ? (
          <g className="pulse-eye pulse-eye-caps" stroke="var(--pulse-eye)" strokeWidth="3.8" strokeLinecap="round">
            <path
              d={`M ${(22.2 + ox).toFixed(1)} ${(35.2 + oy).toFixed(1)} Q ${(26.2 + ox).toFixed(1)} ${(28.5 + oy).toFixed(1)} ${(30.2 + ox).toFixed(1)} ${(35.2 + oy).toFixed(1)}`}
            />
            <path
              d={`M ${(34.8 + ox).toFixed(1)} ${(35.2 + oy).toFixed(1)} Q ${(38.8 + ox).toFixed(1)} ${(28.5 + oy).toFixed(1)} ${(42.8 + ox).toFixed(1)} ${(35.2 + oy).toFixed(1)}`}
            />
          </g>
        ) : mood === 'care' ? (
          <g className="pulse-eye pulse-eye-caps" fill="var(--pulse-eye)">
            <rect
              className="pulse-eye-l"
              x={(23.5 + ox).toFixed(1)}
              y={(27.2 + oy).toFixed(1)}
              width="5.2"
              height="12.6"
              rx="2.6"
            />
            <rect
              className="pulse-eye-r"
              x={(35.8 + ox).toFixed(1)}
              y={(30.2 + oy).toFixed(1)}
              width="5.0"
              height="7.8"
              rx="2.5"
            />
          </g>
        ) : mood === 'excited' ? (
          <g className="pulse-eye pulse-eye-caps" fill="var(--pulse-eye)">
            <rect
              className="pulse-eye-l"
              x={(23.6 + ox).toFixed(1)}
              y={(27.4 + oy).toFixed(1)}
              width="5.2"
              height="12.2"
              rx="2.6"
            />
            <rect
              className="pulse-eye-r"
              x={(35.2 + ox).toFixed(1)}
              y={(27.4 + oy).toFixed(1)}
              width="5.0"
              height="11.8"
              rx="2.5"
            />
          </g>
        ) : (
          <g className="pulse-eye pulse-eye-caps" fill="var(--pulse-eye)">
            <rect
              className="pulse-eye-l"
              x={(24.0 + ox).toFixed(1)}
              y={(28.0 + oy).toFixed(1)}
              width="4.9"
              height="11.4"
              rx="2.45"
            />
            <rect
              className="pulse-eye-r"
              x={(35.4 + ox).toFixed(1)}
              y={(28.0 + oy).toFixed(1)}
              width="4.6"
              height="11.0"
              rx="2.3"
            />
          </g>
        )}
      </g>
    </svg>
  );
}

export interface PulseCompanionProps {
  selectedDay: string;
  latestDay: string;
  platform: DashboardPlatform;
  deviceType?: 'ios' | 'android';
  metric: PulseHomeMetric;
  attrMode: PulseAttrMode;
  current?: OverviewTrendPoint;
  previous?: OverviewTrendPoint;
  previousDay?: OverviewTrendPoint;
  alerts: DashboardGmvAnomalyResponse['alerts'];
  anomalyDates: readonly string[];
  composition?: readonly PulseCompositionItem[];
  loading: boolean;
  search: string;
  onSelectDay: (date: string) => void;
  onSelectSpecialist: (specialist: PulseSpecialistId) => void;
  monitorAvailable?: boolean;
  onOpenEvidence?: () => void;
}

const QUICK_PROMPTS = [
  { label: '当日大盘核心拆解', query: '当日大盘核心拆解' },
  { label: '主动付费与转化表现', query: '主动付费转化怎么样' },
  { label: '续订率变化核对', query: '续订率变化' },
  { label: '核查确认异动日', query: '为什么有异动' },
] as const;

export function PulseCompanion({
  selectedDay,
  latestDay,
  platform,
  deviceType,
  metric,
  attrMode,
  current,
  previous,
  previousDay,
  alerts,
  anomalyDates,
  composition,
  loading,
  search,
  onSelectDay,
  onSelectSpecialist,
  monitorAvailable = false,
  onOpenEvidence,
}: PulseCompanionProps) {
  const navigate = useNavigate();
  const [dialogOpen, setDialogOpen] = useState(false);
  const [query, setQuery] = useState('');
  const [askedText, setAskedText] = useState('');
  const [answer, setAnswer] = useState<PulseAnswer | null>(null);
  const [blink, setBlink] = useState(false);
  const [wink, setWink] = useState(false);
  const [smile, setSmile] = useState(false);
  const [poked, setPoked] = useState(false);
  const [handoffActive, setHandoffActive] = useState(false);
  const [whisper, setWhisper] = useState('');
  const whisperIdx = useRef(0);
  const whisperTimer = useRef<number | undefined>(undefined);
  const pokeTimer = useRef<number | undefined>(undefined);
  const reactTimer = useRef<number | undefined>(undefined);
  const stageRef = useRef<HTMLButtonElement>(null);
  const gazeRef = useRef<HTMLSpanElement>(null);
  const eyesRef = useRef<SVGGElement>(null);
  const standbyRefs = useRef<Partial<Record<PulseSpecialistId, HTMLButtonElement | null>>>({});
  const standbyEyeRefs = useRef<Partial<Record<PulseSpecialistId, SVGGElement | null>>>({});
  const prevSpecRef = useRef<PulseSpecialistId | null>(null);

  const latestAnomalyDate = useMemo(
    () => (anomalyDates.length ? [...anomalyDates].sort().at(-1) : undefined),
    [anomalyDates],
  );
  const briefing = useMemo(
    () =>
      buildPulseBriefing({
        selectedDay,
        platform,
        metric,
        attrMode,
        current,
        previous,
        previousDay,
        alerts,
        latestAnomalyDate,
        monitorAvailable: monitorAvailable && Boolean(onOpenEvidence),
      }),
    [selectedDay, platform, metric, attrMode, current, previous, previousDay, alerts, latestAnomalyDate, monitorAvailable, onOpenEvidence],
  );

  const activeSpec = briefing.specialist;
  const specMeta = PULSE_SQUAD[activeSpec];
  const standbyList = useMemo(
    () => PULSE_SQUAD_ORDER.filter((id) => id !== activeSpec),
    [activeSpec],
  );
  const hasDayAnomaly = useMemo(
    () => alerts.some((item) => item.period === selectedDay && item.platform === platform),
    [alerts, selectedDay, platform],
  );
  const hasDownAnomaly = useMemo(
    () => alerts.some((item) => item.period === selectedDay && item.platform === platform && item.direction === 'down'),
    [alerts, selectedDay, platform],
  );
  const reportHref = `/report?platform=${platform === 'all' ? 'web' : platform}`;

  const showWhisper = useCallback((text: string) => {
    setWhisper(text);
    window.clearTimeout(whisperTimer.current);
    whisperTimer.current = window.setTimeout(() => setWhisper(''), 2800);
  }, []);

  const triggerBounce = useCallback(() => {
    setPoked(false);
    window.clearTimeout(pokeTimer.current);
    window.requestAnimationFrame(() => {
      setPoked(true);
      pokeTimer.current = window.setTimeout(() => setPoked(false), 520);
    });
  }, []);

  // Pulse the waveform & subtle hop when specialist hands off cleanly.
  useEffect(() => {
    if (prevSpecRef.current && prevSpecRef.current !== activeSpec) {
      setHandoffActive(true);
      triggerBounce();
      const timer = window.setTimeout(() => setHandoffActive(false), 850);
      prevSpecRef.current = activeSpec;
      return () => window.clearTimeout(timer);
    }
    prevSpecRef.current = activeSpec;
    return undefined;
  }, [activeSpec, triggerBounce]);

  // Self-parking 60fps pointer eye tracker: caches element centers, stops RAF once settled, zero idle CPU.
  useEffect(() => {
    if (typeof window === 'undefined') return undefined;
    const mq = window.matchMedia?.('(prefers-reduced-motion: reduce)');
    let isReduced = Boolean(mq?.matches);
    const pointer = { active: false, x: 0, y: 0 };
    const mainTarget = { x: 0, y: 0 };
    const eyePos = { x: 0, y: 0 };
    const headPos = { x: 0, y: 0 };
    const standbyPos: Record<PulseSpecialistId, { x: number; y: number }> = {
      cloud: { x: 0, y: 0 },
      bean: { x: 0, y: 0 },
      clover: { x: 0, y: 0 },
      drop: { x: 0, y: 0 },
    };
    const standbyTargets: Record<PulseSpecialistId, { x: number; y: number }> = {
      cloud: { x: 0, y: 0 },
      bean: { x: 0, y: 0 },
      clover: { x: 0, y: 0 },
      drop: { x: 0, y: 0 },
    };
    let centersDirty = true;
    let mainCenter: { cx: number; cy: number } | null = null;
    const standbyCenters: Partial<Record<PulseSpecialistId, { cx: number; cy: number } | null>> = {};
    let rafId = 0;

    const refreshCenters = () => {
      const stageRect = stageRef.current?.getBoundingClientRect();
      mainCenter =
        stageRect && (stageRect.width || stageRect.height)
          ? { cx: stageRect.left + stageRect.width / 2, cy: stageRect.top + stageRect.height / 2 }
          : null;
      for (const id of PULSE_SQUAD_ORDER) {
        const rect = standbyRefs.current[id]?.getBoundingClientRect();
        standbyCenters[id] =
          rect && (rect.width || rect.height) ? { cx: rect.left + rect.width / 2, cy: rect.top + rect.height / 2 } : null;
      }
      centersDirty = false;
    };

    const vectorFromCenter = (center: { cx: number; cy: number } | null | undefined, radius: number) => {
      if (!pointer.active || !center) return { x: 0, y: 0 };
      const dx = pointer.x - center.cx;
      const dy = pointer.y - center.cy;
      const dist = Math.hypot(dx, dy);
      if (dist < 1) return { x: 0, y: 0 };
      const mag = Math.tanh(dist / radius);
      return { x: (dx / dist) * mag, y: (dy / dist) * mag };
    };

    const updateTargets = () => {
      if (centersDirty) refreshCenters();
      const nextMain = vectorFromCenter(mainCenter, 170);
      mainTarget.x = nextMain.x;
      mainTarget.y = nextMain.y;
      for (const id of PULSE_SQUAD_ORDER) {
        const next = vectorFromCenter(standbyCenters[id], 190);
        standbyTargets[id].x = next.x;
        standbyTargets[id].y = next.y;
      }
    };

    const applyTransforms = () => {
      if (gazeRef.current) {
        gazeRef.current.style.transform = `translate(${(headPos.x * 2.4).toFixed(2)}px, ${(headPos.y * 1.5).toFixed(2)}px) rotate(${(headPos.x * 5.2).toFixed(2)}deg)`;
      }
      if (eyesRef.current) {
        const tx = eyePos.x * 5.8;
        const ty = eyePos.y * 3.8;
        const sx = (1 - Math.abs(eyePos.x) * 0.08).toFixed(3);
        eyesRef.current.setAttribute(
          'transform',
          `translate(${(32 + tx).toFixed(2)} ${(33 + ty).toFixed(2)}) scale(${sx} 1) translate(-32 -33)`,
        );
      }
      for (const id of PULSE_SQUAD_ORDER) {
        const eyeEl = standbyEyeRefs.current[id];
        if (!eyeEl) continue;
        const cur = standbyPos[id];
        const sx = (1 - Math.abs(cur.x) * 0.07).toFixed(3);
        eyeEl.setAttribute(
          'transform',
          `translate(${(32 + cur.x * 5.0).toFixed(2)} ${(33 + cur.y * 3.2).toFixed(2)}) scale(${sx} 1) translate(-32 -33)`,
        );
      }
    };

    const tick = () => {
      rafId = 0;
      if (document.hidden || isReduced) return;

      eyePos.x += (mainTarget.x - eyePos.x) * 0.18;
      eyePos.y += (mainTarget.y - eyePos.y) * 0.18;
      headPos.x += (mainTarget.x - headPos.x) * 0.09;
      headPos.y += (mainTarget.y - headPos.y) * 0.09;

      let maxDelta = Math.max(
        Math.abs(mainTarget.x - eyePos.x),
        Math.abs(mainTarget.y - eyePos.y),
        Math.abs(mainTarget.x - headPos.x),
        Math.abs(mainTarget.y - headPos.y),
      );

      for (const id of PULSE_SQUAD_ORDER) {
        if (!standbyEyeRefs.current[id]) continue;
        const target = standbyTargets[id];
        const cur = standbyPos[id];
        cur.x += (target.x - cur.x) * 0.16;
        cur.y += (target.y - cur.y) * 0.16;
        maxDelta = Math.max(maxDelta, Math.abs(target.x - cur.x), Math.abs(target.y - cur.y));
      }

      if (maxDelta < 0.002) {
        eyePos.x = mainTarget.x;
        eyePos.y = mainTarget.y;
        headPos.x = mainTarget.x;
        headPos.y = mainTarget.y;
        for (const id of PULSE_SQUAD_ORDER) {
          standbyPos[id].x = standbyTargets[id].x;
          standbyPos[id].y = standbyTargets[id].y;
        }
        applyTransforms();
        return;
      }

      applyTransforms();
      rafId = window.requestAnimationFrame(tick);
    };

    const scheduleTick = () => {
      if (isReduced || document.hidden || rafId) return;
      rafId = window.requestAnimationFrame(tick);
    };

    const onPointerMove = (event: PointerEvent) => {
      if (isReduced) return;
      pointer.active = true;
      pointer.x = event.clientX;
      pointer.y = event.clientY;
      updateTargets();
      scheduleTick();
    };
    const onPointerLeave = () => {
      pointer.active = false;
      updateTargets();
      scheduleTick();
    };
    const markDirty = () => {
      centersDirty = true;
    };
    const onReducedChange = (event: MediaQueryListEvent) => {
      isReduced = event.matches;
      if (isReduced) {
        if (rafId) {
          window.cancelAnimationFrame(rafId);
          rafId = 0;
        }
        pointer.active = false;
        mainTarget.x = 0;
        mainTarget.y = 0;
        eyePos.x = 0;
        eyePos.y = 0;
        headPos.x = 0;
        headPos.y = 0;
        for (const id of PULSE_SQUAD_ORDER) {
          standbyTargets[id].x = 0;
          standbyTargets[id].y = 0;
          standbyPos[id].x = 0;
          standbyPos[id].y = 0;
        }
        applyTransforms();
      }
    };

    window.addEventListener('pointermove', onPointerMove, { passive: true });
    window.addEventListener('resize', markDirty, { passive: true });
    window.addEventListener('scroll', markDirty, { passive: true, capture: true });
    document.documentElement.addEventListener('pointerleave', onPointerLeave);
    mq?.addEventListener?.('change', onReducedChange);

    return () => {
      if (rafId) window.cancelAnimationFrame(rafId);
      window.removeEventListener('pointermove', onPointerMove);
      window.removeEventListener('resize', markDirty);
      window.removeEventListener('scroll', markDirty, true);
      document.documentElement.removeEventListener('pointerleave', onPointerLeave);
      mq?.removeEventListener?.('change', onReducedChange);
    };
  }, [activeSpec]);

  useEffect(() => {
    if (typeof window === 'undefined') return undefined;
    const reduced = () => Boolean(window.matchMedia?.('(prefers-reduced-motion: reduce)').matches);
    let loopTimer = 0;
    let endTimer = 0;
    const schedule = () => {
      loopTimer = window.setTimeout(
        () => {
          if (!document.hidden && !reduced()) {
            setBlink(true);
            endTimer = window.setTimeout(() => setBlink(false), 115);
          }
          schedule();
        },
        3000 + Math.random() * 2800,
      );
    };
    schedule();
    return () => {
      window.clearTimeout(loopTimer);
      window.clearTimeout(endTimer);
    };
  }, []);

  // Global Cmd/Ctrl + K shortcut to open Pollo Pulse.
  useEffect(() => {
    const onKeyDown = (event: KeyboardEvent) => {
      if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === 'k') {
        event.preventDefault();
        setDialogOpen((open) => !open);
      }
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, []);

  useEffect(
    () => () => {
      window.clearTimeout(whisperTimer.current);
      window.clearTimeout(pokeTimer.current);
      window.clearTimeout(reactTimer.current);
    },
    [],
  );

  const handlePoke = () => {
    triggerBounce();
    window.clearTimeout(reactTimer.current);
    if (briefing.mood === 'excited') {
      setSmile(true);
      reactTimer.current = window.setTimeout(() => setSmile(false), 620);
    } else {
      setWink(true);
      reactTimer.current = window.setTimeout(() => setWink(false), 260);
    }
    const lines = buildPulseWhispers({
      specialist: activeSpec,
      selectedDay,
      current,
      previous,
      composition,
      hasDownAnomaly,
    });
    showWhisper(lines[whisperIdx.current % lines.length]);
    whisperIdx.current += 1;
  };

  const handleStandbyClick = (id: PulseSpecialistId) => {
    onSelectSpecialist(id);
    showWhisper(`已切换至${PULSE_SQUAD[id].label}`);
  };

  const askPulse = (question: string) => {
    const clean = question.trim();
    if (!clean) return;
    setAskedText(clean);
    setAnswer(
      buildPulseAnswer({
        query: clean,
        selectedDay,
        platform,
        current,
        previous,
        alerts,
        composition,
        latestAnomalyDate,
      }),
    );
  };

  const filteredViews = useMemo(() => {
    const q = query.trim().toLowerCase();
    if (!q) return DASHBOARD_VIEWS;
    return DASHBOARD_VIEWS.filter(
      (view) => view.label.toLowerCase().includes(q) || view.description.toLowerCase().includes(q),
    );
  }, [query]);

  const defaultBaseline = selectedDay ? shiftDay(selectedDay, -7) : '';
  const showLatestCta = Boolean(latestDay) && Boolean(selectedDay) && selectedDay !== latestDay;
  const canInspectEvidence = monitorAvailable && Boolean(onOpenEvidence);

  const scrollToActions = () => {
    const target = document.getElementById('daily-calendar-title')?.closest('section');
    if (!target) return;
    const reduced = window.matchMedia?.('(prefers-reduced-motion: reduce)').matches;
    target.scrollIntoView({ behavior: reduced ? 'auto' : 'smooth', block: 'center' });
  };

  const renderGuide = (guide: PulseGuideAction) => {
    if (guide.kind === 'chain') {
      const to = chainContextHref({
        platform,
        analysisDate: selectedDay,
        baselineDate: guide.baselineDate || defaultBaseline,
        chainType: guide.chainType,
        deviceType,
      });
      return (
        <Link key={guide.id} className="pulse-guide-link" data-primary={guide.primary || undefined} to={to}>
          <span>{guide.label}</span>
          <ArrowUpRight size={12} aria-hidden="true" />
        </Link>
      );
    }
    if (guide.kind === 'payment') {
      const to = paymentContextHref({
        platform,
        date: selectedDay,
        deviceType,
        payType: guide.payType,
        income: guide.income,
      });
      return (
        <Link key={guide.id} className="pulse-guide-link" data-primary={guide.primary || undefined} to={to}>
          <span>{guide.label}</span>
          <ArrowUpRight size={12} aria-hidden="true" />
        </Link>
      );
    }
    if (guide.kind === 'report') {
      return (
        <Link key={guide.id} className="pulse-guide-link" data-primary={guide.primary || undefined} to={reportHref}>
          <span>{guide.label}</span>
          <ArrowUpRight size={12} aria-hidden="true" />
        </Link>
      );
    }
    if (guide.kind === 'data') {
      return (
        <Link
          key={guide.id}
          className="pulse-guide-link"
          data-primary={guide.primary || undefined}
          to={dashboardHref('data', search)}
        >
          <span>{guide.label}</span>
          <ArrowUpRight size={12} aria-hidden="true" />
        </Link>
      );
    }
    if (guide.kind === 'evidence') {
      return (
        <button
          key={guide.id}
          type="button"
          className="pulse-guide-link"
          data-primary={guide.primary || undefined}
          onClick={onOpenEvidence}
        >
          <span>{guide.label}</span>
          <ArrowUpRight size={12} aria-hidden="true" />
        </button>
      );
    }
    if (guide.kind === 'date') {
      return (
        <button
          key={guide.id}
          type="button"
          className="pulse-guide-link"
          data-primary={guide.primary || undefined}
          onClick={() => onSelectDay(guide.date)}
        >
          <span>{guide.label}</span>
          <ArrowUpRight size={12} aria-hidden="true" />
        </button>
      );
    }
    return (
      <button
        key={guide.id}
        type="button"
        className="pulse-guide-link"
        data-primary={guide.primary || undefined}
        onClick={scrollToActions}
      >
        <span>{guide.label}</span>
        <ArrowDown size={12} aria-hidden="true" />
      </button>
    );
  };

  return (
    <>
      <section
        className="pulse-bar"
        aria-label="Pollo Pulse 每日简报"
        data-mood={briefing.mood}
        data-signal={loading || handoffActive ? 'active' : 'idle'}
        style={{ '--pulse-bot-color': specMeta.colorVar } as CSSProperties}
      >
        <div className="pulse-bar-left">
          <button
            ref={stageRef}
            type="button"
            className="pulse-stage"
            data-poked={poked || undefined}
            aria-label={`Pollo Pulse ${specMeta.label}，点击查看要点`}
            onClick={handlePoke}
          >
            <span ref={gazeRef} className="pulse-gaze">
              <span className="pulse-motion">
                <PulseBotGlyph
                  specialist={activeSpec}
                  mood={briefing.mood}
                  blink={blink}
                  wink={wink}
                  smile={smile}
                  eyesRef={eyesRef}
                />
              </span>
            </span>
            <span className="pulse-stage-tip" aria-hidden="true">
              {specMeta.hint}
            </span>
            <span className="pulse-whisper" role="status" aria-live="polite" data-open={Boolean(whisper) || undefined}>
              {whisper}
            </span>
          </button>

          <span className="pulse-signal" aria-hidden="true">
            <i />
            <i />
            <i />
            <i />
            <i />
            <i />
          </span>

          <div className="pulse-copy">
            <div className="pulse-headline-row">
              <strong className="pulse-headline">{briefing.headline}</strong>
              {canInspectEvidence ? (
                <button
                  type="button"
                  className="pulse-pill pulse-pill-btn"
                  data-tone={briefing.badgeTone}
                  onClick={onOpenEvidence}
                  title="查看多基线异动交叉核验"
                  aria-label={`${briefing.badgeText}，点击查看异动核验详情`}
                >
                  {briefing.badgeText}
                </button>
              ) : (
                <span className="pulse-pill" data-tone={briefing.badgeTone}>
                  {briefing.badgeText}
                </span>
              )}
            </div>
            <p className="pulse-summary">{briefing.summary}</p>
            {briefing.guides.length > 0 && (
              <div className="pulse-guides" role="group" aria-label="建议核查入口">
                {briefing.guides.map(renderGuide)}
              </div>
            )}
          </div>
        </div>

        <div className="pulse-dock">
          <div className="pulse-standby" role="group" aria-label="切换分析专员">
            {standbyList.map((id) => {
              const meta = PULSE_SQUAD[id];
              return (
                <button
                  key={id}
                  ref={(el) => {
                    standbyRefs.current[id] = el;
                  }}
                  type="button"
                  className="pulse-standby-btn"
                  aria-label={meta.hint}
                  onClick={() => handleStandbyClick(id)}
                >
                  <PulseBotGlyph
                    specialist={id}
                    mood="happy"
                    eyesRef={(el) => {
                      standbyEyeRefs.current[id] = el;
                    }}
                    className="pulse-standby-svg"
                  />
                  <span className="pulse-standby-tip">{meta.hint}</span>
                </button>
              );
            })}
          </div>

          <span className="pulse-dock-sep" aria-hidden="true" />

          <button
            type="button"
            className="pulse-ask-trigger"
            aria-label="打开 Pollo Pulse 对话与快捷跳转"
            onClick={() => setDialogOpen(true)}
          >
            <span className="pulse-ask-left">
              <WorkbenchIcon name="chat" active />
              <span>{briefing.promptHint}</span>
            </span>
            <kbd className="pulse-kbd">⌘K</kbd>
          </button>

          {showLatestCta && (
            <button type="button" className="pulse-cta" onClick={() => onSelectDay(latestDay)}>
              回最新日 {latestDay.slice(5).replace('-', '/')}
            </button>
          )}
        </div>
        <span className="pulse-sync-beam" data-active={loading || undefined} aria-hidden="true" />
      </section>

      <Dialog open={dialogOpen} onOpenChange={setDialogOpen}>
        <DialogContent className="pulse-dialog" data-astryx-theme="pollo-v62" showCloseButton={false}>
          <DialogHeader className="sr-only">
            <DialogTitle>Pollo Pulse 分析助手</DialogTitle>
            <DialogDescription>提问当日 GMV 指标变化、切换专职分析视角或跳转页面。</DialogDescription>
          </DialogHeader>

          <form
            className="pulse-dialog-input-row"
            onSubmit={(event) => {
              event.preventDefault();
              askPulse(query);
            }}
          >
            <span className="pulse-dialog-mini" aria-hidden="true">
              <PulseBotGlyph specialist={answer?.specialist ?? activeSpec} mood="happy" className="pulse-dialog-svg" />
            </span>
            <input
              type="text"
              className="pulse-dialog-input"
              autoFocus
              aria-label="向 Pollo Pulse 提问或搜索页面"
              placeholder="问 Pulse（例：续订率变化、为什么有异动）或搜索页面…"
              value={query}
              onChange={(event) => setQuery(event.target.value)}
            />
            <button
              type="button"
              className="pulse-dialog-close"
              aria-label="关闭 Pollo Pulse"
              onClick={() => setDialogOpen(false)}
            >
              <X size={15} aria-hidden="true" />
            </button>
          </form>

          <div className="pulse-dialog-body">
            {answer && (
              <div className="pulse-chat" aria-live="polite">
                <div className="pulse-bubble-user">{askedText}</div>
                <div className="pulse-bubble-bot">
                  <strong>
                    {PULSE_SQUAD[answer.specialist].label} · {answer.title}
                  </strong>
                  <p>{answer.body}</p>
                  {answer.action && (
                    <button
                      type="button"
                      className="pulse-inline-action"
                      onClick={() => {
                        if (answer.action?.kind === 'specialist' && answer.action.specialist) {
                          onSelectSpecialist(answer.action.specialist);
                        } else if (answer.action?.kind === 'date' && answer.action.date) {
                          onSelectDay(answer.action.date);
                        } else if (answer.action?.kind === 'report') {
                          navigate(reportHref);
                        } else if (answer.action?.kind === 'chain') {
                          navigate(
                            chainContextHref({
                              platform,
                              analysisDate: selectedDay,
                              baselineDate: defaultBaseline,
                              chainType: answer.action.chainType || 'active',
                              deviceType,
                            }),
                          );
                        } else if (answer.action?.kind === 'payment') {
                          navigate(
                            paymentContextHref({
                              platform,
                              date: selectedDay,
                              deviceType,
                              payType: answer.action.payType,
                              income: answer.action.income,
                            }),
                          );
                        }
                        setDialogOpen(false);
                      }}
                    >
                      {answer.action.label}
                    </button>
                  )}
                </div>
              </div>
            )}

            <div className="pulse-dialog-section">
              <div className="pulse-dialog-label">快捷提问</div>
              <div className="pulse-prompt-row">
                {QUICK_PROMPTS.map((item) => (
                  <button
                    key={item.label}
                    type="button"
                    className="pulse-prompt-chip"
                    onClick={() => {
                      askPulse(item.query);
                    }}
                  >
                    {item.label}
                  </button>
                ))}
              </div>
            </div>

            <div className="pulse-dialog-section">
              <div className="pulse-dialog-label">切换分析专员</div>
              <div className="pulse-squad-grid">
                {PULSE_SQUAD_ORDER.map((id) => {
                  const meta = PULSE_SQUAD[id];
                  return (
                    <button
                      key={id}
                      type="button"
                      className="pulse-squad-option"
                      data-active={id === activeSpec || undefined}
                      onClick={() => {
                        handleStandbyClick(id);
                        setDialogOpen(false);
                      }}
                    >
                      <PulseBotGlyph specialist={id} mood="happy" className="pulse-squad-option-svg" />
                      <span>
                        <strong>{meta.label}</strong>
                        <small>{meta.hint.split('·')[1]?.trim() || meta.hint}</small>
                      </span>
                    </button>
                  );
                })}
              </div>
            </div>

            <div className="pulse-dialog-section">
              <div className="pulse-dialog-label">直达分析页面</div>
              <div className="pulse-view-list">
                {filteredViews.map((view) => (
                  <Link
                    key={view.id}
                    className="pulse-view-link"
                    to={dashboardHref(view.id, search)}
                    onClick={() => setDialogOpen(false)}
                  >
                    <WorkbenchIcon name={view.icon} />
                    <span>{view.label}</span>
                  </Link>
                ))}
                {!filteredViews.length && <p className="pulse-view-empty">按回车可直接向 Pulse 提问当前数据</p>}
              </div>
            </div>
          </div>

          <div className="pulse-dialog-foot">
            <span>Enter 提问 · Esc 关闭</span>
            {canInspectEvidence ? (
              <button
                type="button"
                className="pulse-foot-link"
                onClick={() => {
                  setDialogOpen(false);
                  onOpenEvidence?.();
                }}
              >
                查看异动交叉核验 ↗
              </button>
            ) : (
              <span>Pollo Pulse</span>
            )}
          </div>
        </DialogContent>
      </Dialog>
    </>
  );
}
