export const RENEWAL_D1_TABLE = 'pollo_da_renewal_cohort_daily';
export const RENEWAL_WAREHOUSE_TABLE = 'mc_prd.ads_pollo_transaction_renewal_cohort_daily_dip';
export const RENEWAL_COLUMNS = [
  'period', 'week_start', 'week_end', 'platform_type', 'plan_tier', 'plan_cycle',
  'expire_sub_cnt', 'expire_user_cnt', 'expire_amount_usd',
  'renew_7d_sub_cnt', 'renew_7d_user_cnt', 'renew_7d_amount_usd',
  'renew_7d_auto_sub_cnt', 'renew_7d_auto_user_cnt', 'renew_7d_auto_amount_usd',
  'renew_7d_amount_rate', 'renew_7d_auto_amount_rate', 'renew_7d_auto_user_rate',
  'is_7d_closed', 'source_etl_time',
] as const;

/** Counts are distinct at each source slice; tier totals cannot reconstruct ALL. */
export function renewalTotalsRows<T extends Record<string, unknown>>(rows: T[]): T[] {
  return rows.some(row => row.plan_tier === 'ALL') ? rows.filter(row => row.plan_tier === 'ALL') : rows;
}

export function renewalRefreshRanges(batchDay: string) {
  const end = Date.parse(`${batchDay}T00:00:00Z`) - 86400000;
  const start = Math.max(Date.parse('2026-05-26T00:00:00Z'), end - 39 * 86400000);
  const ranges: Array<{ start: string; end: string }> = [];
  for (let last = end; last >= start; last -= 7 * 86400000) ranges.push({
    start: new Date(Math.max(start, last - 6 * 86400000)).toISOString().slice(0, 10),
    end: new Date(last).toISOString().slice(0, 10),
  });
  return ranges;
}
