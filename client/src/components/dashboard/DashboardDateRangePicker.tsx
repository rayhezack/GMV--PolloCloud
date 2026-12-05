import { useEffect, useMemo, useRef, useState } from 'react';
import { DateField, DateRangePicker, FieldError } from '@heroui/react';
import { getLocalTimeZone, parseDate, today, type DateValue } from '@internationalized/date';
import { I18nProvider } from 'react-aria-components';
import { CalendarDays, ChevronLeft, ChevronRight } from 'lucide-react';
import { LOCAL_DATA_WINDOW } from '@/lib/local-data-window';
import './dashboard-date-range-picker.css';

type DateRange = { start: DateValue; end: DateValue };
type SelectedRange = { startDate: string; endDate: string };
type PresetKey = '7d' | '14d' | '30d' | '90d';
type PickerTone = 'amber' | 'emerald' | 'blue' | 'violet' | 'neutral';

type Props = {
  selectedRange: SelectedRange;
  ariaLabel?: string;
  isDisabled?: boolean;
  onValidityChange?: (valid: boolean) => void;
  onRangeChange: (range: SelectedRange) => void;
  // Retained for existing callers; local coverage bounds always apply.
  allowLocalSelection?: boolean;
  availableRange?: SelectedRange | null;
};

const WEEKDAYS = ['一', '二', '三', '四', '五', '六', '日'] as const;

const PRESETS: readonly { key: PresetKey; label: string; days: number; tone: Exclude<PickerTone, 'neutral'> }[] = [
  { key: '7d', label: '近7天', days: 7, tone: 'amber' },
  { key: '14d', label: '近14天', days: 14, tone: 'emerald' },
  { key: '30d', label: '近30天', days: 30, tone: 'blue' },
  { key: '90d', label: '近90天', days: 90, tone: 'violet' },
];

const toUtcMs = (iso: string) => Date.parse(`${iso}T12:00:00Z`);

const fromUtcMs = (ms: number) => new Date(ms).toISOString().slice(0, 10);

const shiftIso = (iso: string, days: number) => fromUtcMs(toUtcMs(iso) + days * 86400000);

const inclusiveDays = (startIso: string, endIso: string) =>
  Math.round((toUtcMs(endIso) - toUtcMs(startIso)) / 86400000) + 1;

const monthKeyOf = (iso: string) => {
  const [y, m] = iso.split('-').map(Number);
  return { year: y, month: m }; // month 1..12
};

const addMonths = ({ year, month }: { year: number; month: number }, delta: number) => {
  const idx = year * 12 + (month - 1) + delta;
  return { year: Math.floor(idx / 12), month: (idx % 12) + 1 };
};

const pad2 = (n: number) => String(n).padStart(2, '0');

function buildMonthCells(year: number, month: number) {
  const firstIso = `${year}-${pad2(month)}-01`;
  const firstDay = new Date(toUtcMs(firstIso)).getUTCDay(); // 0=Sun..6=Sat
  const lead = (firstDay + 6) % 7; // Monday-first offset
  const daysInMonth = new Date(Date.UTC(year, month, 0)).getUTCDate();
  const totalCells = Math.ceil((lead + daysInMonth) / 7) * 7;
  const startMs = toUtcMs(firstIso) - lead * 86400000;
  return Array.from({ length: totalCells }, (_, i) => {
    const iso = fromUtcMs(startMs + i * 86400000);
    const [y, m, d] = iso.split('-').map(Number);
    return {
      iso,
      day: d,
      col: i % 7,
      inMonth: y === year && m === month,
    };
  });
}

function formatSlotDate(iso: string | null, showYear: boolean) {
  if (!iso) return '选择日期';
  const [y, m, d] = iso.split('-').map(Number);
  return showYear ? `${y}/${pad2(m)}/${pad2(d)}` : `${m}月${d}日`;
}

function detectPreset(startIso: string | null, endIso: string | null, minDate: string, maxDate: string): PresetKey | null {
  if (!startIso || !endIso || endIso !== maxDate) return null;
  for (const preset of PRESETS) {
    const rawStart = shiftIso(maxDate, -(preset.days - 1));
    const clampedStart = rawStart < minDate ? minDate : rawStart;
    if (clampedStart === startIso) return preset.key;
  }
  return null;
}

export default function DashboardDateRangePicker({
  selectedRange,
  onRangeChange,
  availableRange = LOCAL_DATA_WINDOW,
  ariaLabel = '趋势日期',
  isDisabled = false,
  onValidityChange,
}: Props) {
  const minDate = availableRange?.startDate ?? '2026-01-01';
  const maxDate = availableRange?.endDate ?? today(getLocalTimeZone()).subtract({ days: 1 }).toString();
  const minimum = useMemo(() => parseDate(minDate), [minDate]);
  const maximum = useMemo(() => parseDate(maxDate), [maxDate]);
  const selected = useMemo(() => {
    // A stale URL must not put the picker outside the available data window.
    const clamp = (date: string) => parseDate(date < minDate ? minDate : date > maxDate ? maxDate : date);
    const start = clamp(selectedRange.startDate);
    const end = clamp(selectedRange.endDate);
    return start.compare(end) <= 0 ? { start, end } : { start: end, end: start };
  }, [selectedRange.startDate, selectedRange.endDate, minDate, maxDate]);

  const [value, setValue] = useState<DateRange | null>(selected);
  const [open, setOpen] = useState(false);

  // Interactive calendar state mirroring the reference range-picker choreography.
  const [draftStart, setDraftStart] = useState<string | null>(() => selected.start.toString());
  const [draftEnd, setDraftEnd] = useState<string | null>(() => selected.end.toString());
  const [hoverDate, setHoverDate] = useState<string | null>(null);
  const [picking, setPicking] = useState<'start' | 'end' | null>(null);
  const [activePreset, setActivePreset] = useState<PresetKey | null>(() =>
    detectPreset(selected.start.toString(), selected.end.toString(), minDate, maxDate),
  );
  const [viewMonth, setViewMonth] = useState<{ year: number; month: number }>(() =>
    monthKeyOf(selected.end.toString()),
  );
  const [monthDir, setMonthDir] = useState<'prev' | 'next' | null>(null);
  const wasOpenRef = useRef(false);

  useEffect(() => {
    setValue(selected);
  }, [selected]);

  // Sync draft state when opening the popover or when external range changes while closed.
  useEffect(() => {
    const justOpened = open && !wasOpenRef.current;
    wasOpenRef.current = open;
    if (!justOpened && open) return;
    const s = selected.start.toString();
    const e = selected.end.toString();
    setDraftStart(s);
    setDraftEnd(e);
    setHoverDate(null);
    setPicking(null);
    setActivePreset(detectPreset(s, e, minDate, maxDate));
    // Show the month with the largest share of days when the end month has <= 5 days (e.g., 10/06-11/04 -> Oct).
    const endMonthDay = Number(e.slice(8, 10));
    setViewMonth(endMonthDay <= 5 && s.slice(0, 7) !== e.slice(0, 7) ? monthKeyOf(s) : monthKeyOf(e));
    setMonthDir(null);
  }, [open, selected, minDate, maxDate]);

  const isValid = (range: DateRange) =>
    range.start.compare(minimum) >= 0 && range.end.compare(maximum) <= 0 && range.start.compare(range.end) <= 0;
  const invalid = value !== null && !isValid(value);
  useEffect(() => {
    onValidityChange?.(value !== null && !invalid);
  }, [value, invalid, onValidityChange]);

  const commit = (range: DateRange | null) => {
    setValue(range);
    // Incomplete or invalid keyboard edits never reach the dashboard request.
    if (!range || !isValid(range)) return;
    onRangeChange({ startDate: range.start.toString(), endDate: range.end.toString() });
  };

  const commitIsoRange = (startIso: string, endIso: string, preset: PresetKey | null) => {
    const clampedStart = startIso < minDate ? minDate : startIso > maxDate ? maxDate : startIso;
    const clampedEnd = endIso < minDate ? minDate : endIso > maxDate ? maxDate : endIso;
    const [a, b] = clampedStart <= clampedEnd ? [clampedStart, clampedEnd] : [clampedEnd, clampedStart];
    setDraftStart(a);
    setDraftEnd(b);
    setHoverDate(null);
    setPicking(null);
    setActivePreset(preset ?? detectPreset(a, b, minDate, maxDate));
    commit({ start: parseDate(a), end: parseDate(b) });
  };

  const handleDayClick = (iso: string) => {
    if (iso < minDate || iso > maxDate) return;
    // Clicking the already-selected start date re-anchors to pick a new end date (mirrors video 00:14 -> 00:15).
    if (draftStart && draftEnd && iso === draftStart) {
      setDraftEnd(null);
      setPicking('end');
      setActivePreset(null);
      return;
    }
    // Starting a brand-new range selection.
    if (!draftStart || (draftStart && draftEnd) || picking === 'start') {
      setDraftStart(iso);
      setDraftEnd(null);
      setPicking('end');
      setActivePreset(null);
      return;
    }
    // Completing range selection (automatically orders earlier date as start, later as end).
    const [startIso, endIso] = iso >= draftStart ? [draftStart, iso] : [iso, draftStart];
    commitIsoRange(startIso, endIso, null);
  };

  const handlePresetClick = (preset: (typeof PRESETS)[number]) => {
    const rawStart = shiftIso(maxDate, -(preset.days - 1));
    const startIso = rawStart < minDate ? minDate : rawStart;
    const endDay = Number(maxDate.slice(8, 10));
    const targetMonth =
      preset.days >= 14 && endDay <= 5 && startIso.slice(0, 7) !== maxDate.slice(0, 7)
        ? monthKeyOf(startIso)
        : monthKeyOf(maxDate);
    setMonthDir(null);
    setViewMonth(targetMonth);
    commitIsoRange(startIso, maxDate, preset.key);
  };

  const handleClear = () => {
    setDraftStart(null);
    setDraftEnd(null);
    setHoverDate(null);
    setPicking('start');
    setActivePreset(null);
  };

  const handleSlotClick = (slot: 'start' | 'end') => {
    if (slot === 'start') {
      setDraftStart(null);
      setDraftEnd(null);
      setHoverDate(null);
      setPicking('start');
      setActivePreset(null);
    } else if (draftStart) {
      setDraftEnd(null);
      setPicking('end');
      setActivePreset(null);
    } else {
      setPicking('start');
    }
  };

  const minMonth = monthKeyOf(minDate);
  const maxMonth = monthKeyOf(maxDate);
  const canPrevMonth =
    viewMonth.year > minMonth.year || (viewMonth.year === minMonth.year && viewMonth.month > minMonth.month);
  const canNextMonth =
    viewMonth.year < maxMonth.year || (viewMonth.year === maxMonth.year && viewMonth.month < maxMonth.month);

  const stepMonth = (delta: -1 | 1) => {
    if (delta < 0 && !canPrevMonth) return;
    if (delta > 0 && !canNextMonth) return;
    setMonthDir(delta < 0 ? 'prev' : 'next');
    setViewMonth((cur) => addMonths(cur, delta));
  };

  const cells = useMemo(() => buildMonthCells(viewMonth.year, viewMonth.month), [viewMonth.year, viewMonth.month]);

  // Compute live visual display range (committed range OR live hover preview while picking end date).
  const isHoverPreview = Boolean(draftStart && !draftEnd && hoverDate && hoverDate >= minDate && hoverDate <= maxDate);
  const dispStart =
    draftStart && draftEnd
      ? draftStart
      : isHoverPreview && draftStart && hoverDate
        ? hoverDate < draftStart
          ? hoverDate
          : draftStart
        : draftStart;
  const dispEnd =
    draftStart && draftEnd
      ? draftEnd
      : isHoverPreview && draftStart && hoverDate
        ? hoverDate < draftStart
          ? draftStart
          : hoverDate
        : draftStart;

  const spanDays = dispStart && dispEnd ? inclusiveDays(dispStart, dispEnd) : null;
  const durationLabel =
    draftStart && draftEnd && spanDays != null
      ? `${spanDays} 天`
      : isHoverPreview && spanDays != null
        ? `${spanDays} 天`
        : draftStart && !draftEnd
          ? '选结束日'
          : '选择日期';

  const activeTone: PickerTone = !draftStart
    ? 'neutral'
    : activePreset
      ? PRESETS.find((p) => p.key === activePreset)?.tone ?? 'blue'
      : 'blue';

  const showYearInSlots = Boolean(
    draftStart && draftEnd && draftStart.slice(0, 4) !== draftEnd.slice(0, 4),
  );

  return (
    <I18nProvider locale="zh-CN">
      <DateRangePicker
        className="dashboard-date-picker"
        aria-label={ariaLabel}
        isDisabled={isDisabled}
        granularity="day"
        shouldForceLeadingZeros
        minValue={minimum}
        maxValue={maximum}
        value={value}
        onChange={commit}
        isInvalid={invalid}
        isOpen={open}
        onOpenChange={setOpen}
      >
        <DateField.Group
          className="dashboard-date-picker__group"
          onClickCapture={(event) => {
            if (!(event.target instanceof Element) || event.target.closest('[data-slot="date-range-picker-trigger"]'))
              return;
            setOpen(true);
          }}
        >
          <DateField.Input slot="start" aria-label="开始日期" className="dashboard-date-picker__input">
            {(segment) => (
              <DateField.Segment segment={segment.type === 'literal' ? { ...segment, text: '/' } : segment} />
            )}
          </DateField.Input>
          <DateRangePicker.RangeSeparator>–</DateRangePicker.RangeSeparator>
          <DateField.Input slot="end" aria-label="结束日期" className="dashboard-date-picker__input">
            {(segment) => (
              <DateField.Segment segment={segment.type === 'literal' ? { ...segment, text: '/' } : segment} />
            )}
          </DateField.Input>
          <DateField.Suffix>
            <DateRangePicker.Trigger aria-label="打开日历">
              <DateRangePicker.TriggerIndicator>
                <CalendarDays aria-hidden="true" size={16} />
              </DateRangePicker.TriggerIndicator>
            </DateRangePicker.Trigger>
          </DateField.Suffix>
        </DateField.Group>
        <FieldError className="dashboard-date-picker__error">
          请选择 {minDate} 至 {maxDate} 内的有效日期范围
        </FieldError>
        <DateRangePicker.Popover
          className="dashboard-date-picker__popover drp-sheet"
          placement="bottom end"
          shouldFlip
          offset={8}
          aria-label={`选择${ariaLabel}`}
        >
          <div className="drp-card" data-tone={activeTone}>
            <div className="drp-head">
              <strong className="drp-title">{ariaLabel}</strong>
              <span
                className="drp-duration"
                data-empty={!draftStart || (draftStart && !draftEnd && !isHoverPreview) || undefined}
              >
                {durationLabel}
              </span>
            </div>

            <div className="drp-slots">
              <button
                type="button"
                className="drp-slot"
                data-active={picking === 'start' || (!draftStart && !draftEnd) || undefined}
                data-placeholder={!draftStart || undefined}
                onClick={() => handleSlotClick('start')}
              >
                <span className="drp-slot-label">开始日期</span>
                <strong className="drp-slot-value">{formatSlotDate(draftStart, showYearInSlots)}</strong>
              </button>
              <button
                type="button"
                className="drp-slot"
                data-active={picking === 'end' || (Boolean(draftStart) && !draftEnd) || undefined}
                data-placeholder={!draftEnd || undefined}
                onClick={() => handleSlotClick('end')}
              >
                <span className="drp-slot-label">结束日期</span>
                <strong className="drp-slot-value">{formatSlotDate(draftEnd, showYearInSlots)}</strong>
              </button>
            </div>

            <div className="drp-body">
              <div className="drp-month-row">
                <span className="drp-month-label" aria-live="polite">
                  <strong>{viewMonth.month}月</strong>
                  <span>{viewMonth.year}年</span>
                </span>
                <div className="drp-month-nav">
                  <button
                    type="button"
                    className="drp-nav-btn"
                    aria-label="上一个月"
                    disabled={!canPrevMonth}
                    onClick={() => stepMonth(-1)}
                  >
                    <ChevronLeft size={15} aria-hidden="true" />
                  </button>
                  <button
                    type="button"
                    className="drp-nav-btn"
                    aria-label="下一个月"
                    disabled={!canNextMonth}
                    onClick={() => stepMonth(1)}
                  >
                    <ChevronRight size={15} aria-hidden="true" />
                  </button>
                </div>
              </div>

              <div className="drp-weekdays" aria-hidden="true">
                {WEEKDAYS.map((w) => (
                  <span key={w}>{w}</span>
                ))}
              </div>

              <div
                key={`${viewMonth.year}-${viewMonth.month}`}
                className="drp-grid"
                data-dir={monthDir || undefined}
                role="grid"
                aria-label={`${ariaLabel}日历，${viewMonth.year}年${viewMonth.month}月`}
                onPointerLeave={() => setHoverDate(null)}
                onKeyDown={(event) => {
                  const step =
                    event.key === 'ArrowRight'
                      ? 1
                      : event.key === 'ArrowLeft'
                        ? -1
                        : event.key === 'ArrowDown'
                          ? 7
                          : event.key === 'ArrowUp'
                            ? -7
                            : 0;
                  if (step !== 0) {
                    const buttons = Array.from(
                      event.currentTarget.querySelectorAll<HTMLButtonElement>('.drp-day-btn:not(:disabled)'),
                    );
                    const idx = buttons.indexOf(document.activeElement as HTMLButtonElement);
                    if (idx >= 0) {
                      event.preventDefault();
                      const next = buttons[Math.max(0, Math.min(buttons.length - 1, idx + step))];
                      next?.focus();
                    }
                  } else if (event.key === 'PageUp' && canPrevMonth) {
                    event.preventDefault();
                    stepMonth(-1);
                  } else if (event.key === 'PageDown' && canNextMonth) {
                    event.preventDefault();
                    stepMonth(1);
                  }
                }}
              >
                {Array.from({ length: Math.ceil(cells.length / 7) }, (_, rowIdx) => (
                  <div key={rowIdx} className="drp-row" role="row">
                    {cells.slice(rowIdx * 7, rowIdx * 7 + 7).map((cell) => {
                      const disabled = cell.iso < minDate || cell.iso > maxDate;
                      const inRange = Boolean(dispStart && dispEnd && cell.iso >= dispStart && cell.iso <= dispEnd);
                      const isStart = dispStart === cell.iso;
                      const isEnd = dispEnd === cell.iso;
                      const isSingle = isStart && isEnd;
                      // During hover preview, keep the anchor solid and render the hovered endpoint inside the soft pill cap.
                      const isAnchorSolid =
                        (draftStart && draftEnd && (isStart || isEnd)) ||
                        (draftStart && !draftEnd && cell.iso === draftStart);
                      const isHoverTip = Boolean(isHoverPreview && hoverDate === cell.iso && cell.iso !== draftStart);
                      const showBand = inRange && !isSingle;
                      const bandStart = isStart || (isHoverTip && hoverDate === dispStart);
                      const bandEnd = isEnd || (isHoverTip && hoverDate === dispEnd);
                      const roundLeft = (bandStart && !isAnchorSolid) || (cell.col === 0 && !bandStart);
                      const roundRight = (bandEnd && !isAnchorSolid) || (cell.col === 6 && !bandEnd);
                      const isLatest = cell.iso === maxDate;

                      return (
                        <div
                          key={cell.iso}
                          role="gridcell"
                          aria-selected={inRange || isAnchorSolid || undefined}
                          className="drp-cell"
                          data-outside={!cell.inMonth || undefined}
                          data-in-range={inRange ? 'true' : undefined}
                          data-start={isStart ? 'true' : undefined}
                          data-end={isEnd ? 'true' : undefined}
                          data-solid={isAnchorSolid ? 'true' : undefined}
                          data-preview-tip={isHoverTip ? 'true' : undefined}
                        >
                          {showBand && (
                            <span
                              className="drp-band"
                              aria-hidden="true"
                              data-half-right={isAnchorSolid && isStart ? 'true' : undefined}
                              data-half-left={isAnchorSolid && isEnd ? 'true' : undefined}
                              data-round-left={roundLeft ? 'true' : undefined}
                              data-round-right={roundRight ? 'true' : undefined}
                            />
                          )}
                          <button
                            type="button"
                            className="drp-day-btn"
                            disabled={disabled}
                            aria-label={`${cell.iso}${isLatest ? '（最新数据日）' : ''}`}
                            aria-pressed={isAnchorSolid ? true : undefined}
                            onPointerEnter={() => {
                              if (!disabled && draftStart && !draftEnd) {
                                setHoverDate(cell.iso);
                              }
                            }}
                            onFocus={() => {
                              if (!disabled && draftStart && !draftEnd) {
                                setHoverDate(cell.iso);
                              }
                            }}
                            onClick={() => handleDayClick(cell.iso)}
                          >
                            <span>{cell.day}</span>
                            {isLatest && <i className="drp-latest-dot" aria-hidden="true" />}
                          </button>
                        </div>
                      );
                    })}
                  </div>
                ))}
              </div>
            </div>

            <div className="drp-footer" aria-label="快捷日期范围">
              <div className="drp-presets">
                {PRESETS.map((preset) => (
                  <button
                    key={preset.key}
                    type="button"
                    className="drp-preset-pill"
                    data-tone={preset.tone}
                    data-active={activePreset === preset.key || undefined}
                    onClick={() => handlePresetClick(preset)}
                  >
                    {preset.label}
                  </button>
                ))}
              </div>
              <button type="button" className="drp-clear-btn" onClick={handleClear}>
                清除
              </button>
            </div>
          </div>
        </DateRangePicker.Popover>
      </DateRangePicker>
    </I18nProvider>
  );
}
