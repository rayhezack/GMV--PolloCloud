import { ADS_WAREHOUSE_TABLE, adsCompleteDate } from '../../../shared/ads-source.ts';

// Delivery date: Web first visit (registration fallback), App first installation.
// The fixed registration denominator is D0, not the old registration-day cohort.
export function buildAdsSql(date: string, endDate = date, completeThrough = adsCompleteDate()): string {
  for (const day of [date, endDate, completeThrough]) {
    if (
      !/^\d{4}-\d{2}-\d{2}$/.test(day) ||
      Number.isNaN(Date.parse(`${day}T00:00:00Z`)) ||
      new Date(`${day}T00:00:00Z`).toISOString().slice(0, 10) !== day
    ) {
      throw new Error('广告统计日期无效');
    }
  }
  if (date < '2026-01-01' || endDate < date || endDate > completeThrough)
    throw new Error('请选择2026年起、已完整产出的广告投放日期（北京时间T-2）');
  const partition = date.replace(/-/g, '');
  const endPartition = endDate.replace(/-/g, '');
  const week =
    "CAST(DATEADD(CAST(stat_date AS DATETIME), -CAST(PMOD(WEEKDAY(CAST(stat_date AS DATETIME)) + 2, 7) AS BIGINT), 'dd') AS DATE)";
  return `
SET odps.sql.type.system.odps2=true;
SELECT CAST(stat_date AS STRING) AS period,
  CAST(${week} AS STRING) AS week_start, CAST(DATE_ADD(${week}, 6) AS STRING) AS week_end,
  UPPER(ad_platform) AS channel, UPPER(country) AS country,
  UPPER(source_end) AS platform,
  SUM(COALESCE(cost_usd, 0)) AS cost_usd,
  SUM(COALESCE(impressions, 0)) AS impressions,
  SUM(COALESCE(clicks, 0)) AS clicks,
  SUM(COALESCE(reg_user_cnt_d0, 0)) AS register_user_cnt,
  SUM(COALESCE(gmv_usd_d0, 0)) AS gmv_d0,
  SUM(gmv_usd_d14) AS gmv_d14,
  SUM(gmv_usd_d30) AS gmv_d30,
  SUM(gmv_usd_d60) AS gmv_d60,
  SUM(gmv_usd_d90) AS gmv_d90,
  SUM(gmv_usd_d180) AS gmv_d180,
  COUNT(*) OVER() AS source_row_count
FROM ${ADS_WAREHOUSE_TABLE}
WHERE p_date BETWEEN '${partition}' AND '${endPartition}'
  AND p_date = TO_CHAR(stat_date, 'yyyymmdd')
  AND source_end IN ('WEB', 'APP')
GROUP BY stat_date, UPPER(ad_platform), UPPER(country), UPPER(source_end)
`.trim();
}
