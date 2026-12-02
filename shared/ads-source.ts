export const ADS_D1_TABLE = 'pollo_da_ads_delivery_daily' as const;
export const ADS_WAREHOUSE_TABLE = 'mc_prd.ads_pollo_ad_attribution_delivery_daily_hip' as const;

export function adsCompleteDate(clock = Date.now()) {
  return new Date(clock + 8 * 3600000 - 2 * 86400000).toISOString().slice(0, 10);
}

/** Refresh every D180 cohort, including late registrations and corrected costs. */
export function adsRefreshRanges(batchDay: string) {
  const complete = Date.parse(`${batchDay}T00:00:00Z`) - 2 * 86400000;
  const start = Math.max(Date.parse('2026-01-01T00:00:00Z'), complete - 180 * 86400000);
  const ranges: Array<{ start: string; end: string }> = [];
  for (let first = start; first <= complete; first += 3 * 86400000) {
    ranges.push({
      start: new Date(first).toISOString().slice(0, 10),
      end: new Date(Math.min(first + 2 * 86400000, complete)).toISOString().slice(0, 10),
    });
  }
  return ranges.reverse();
}
