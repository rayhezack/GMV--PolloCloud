type DateWindow = { startDate: string; endDate: string };

const DATE = /^\d{4}-\d{2}-\d{2}$/u;
function readWindow(value: unknown): DateWindow | null {
  if (!value) return null;
  if (typeof value === 'object' && value !== null) {
    const candidate = value as Partial<DateWindow>;
    return typeof candidate.startDate === 'string' && typeof candidate.endDate === 'string' && DATE.test(candidate.startDate) && DATE.test(candidate.endDate)
      ? { startDate: candidate.startDate, endDate: candidate.endDate }
      : null;
  }
  if (typeof value !== 'string') return null;
  const text = value.trim();
  if (!text) return null;
  try {
    const parsed = JSON.parse(text) as unknown;
    return readWindow(parsed);
  } catch {
    const [startDate, endDate] = text.split(/[|,~]/u).map(part => part.trim());
    return startDate && endDate && DATE.test(startDate) && DATE.test(endDate) ? { startDate, endDate } : null;
  }
}

export const LOCAL_DATA_WINDOW = readWindow(import.meta.env.VITE_LOCAL_DATA_WINDOW);
export const LOCAL_REVENUE_WINDOW = readWindow(import.meta.env.VITE_LOCAL_REVENUE_WINDOW) ?? LOCAL_DATA_WINDOW;
