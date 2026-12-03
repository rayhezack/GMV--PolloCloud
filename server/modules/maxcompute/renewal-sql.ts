import { RENEWAL_WAREHOUSE_TABLE } from '../../../shared/renewal-source.ts';

export function buildRenewalSql(start: string, end: string, platform?: string) {
  for (const date of [start, end]) {
    if (!/^\d{4}-\d{2}-\d{2}$/.test(date) || !Number.isFinite(Date.parse(date)) || new Date(date).toISOString().slice(0,10) !== date)
      throw new Error('续订日期无效');
  }
  if (start < '2026-05-26' || start > end) throw new Error('新续订源仅支持2026-05-26及以后');
  if (platform && !['all','web','app'].includes(platform)) throw new Error('续订端无效');
  const scope = platform === 'web' ? "AND platform_type='WEB'" : platform === 'app' ? "AND platform_type IN ('APP','IOS','ANDROID')" : '';
  return `SELECT
    CAST(stat_date AS STRING) AS period,
    CAST(CAST(DATEADD(CAST(stat_date AS DATETIME), -CAST(PMOD(WEEKDAY(CAST(stat_date AS DATETIME))+2,7) AS BIGINT),'dd') AS DATE) AS STRING) AS week_start,
    CAST(DATE_ADD(CAST(DATEADD(CAST(stat_date AS DATETIME), -CAST(PMOD(WEEKDAY(CAST(stat_date AS DATETIME))+2,7) AS BIGINT),'dd') AS DATE),6) AS STRING) AS week_end,
    platform_type,plan_tier,plan_cycle,
    expire_sub_cnt,expire_user_cnt,expire_amount_usd,
    renew_7d_sub_cnt,renew_7d_user_cnt,renew_7d_amount_usd,
    renew_7d_auto_sub_cnt,renew_7d_auto_user_cnt,renew_7d_auto_amount_usd,
    CAST(renew_7d_amount_usd AS DOUBLE)/NULLIF(CAST(expire_amount_usd AS DOUBLE),0) AS renew_7d_amount_rate,
    CAST(renew_7d_auto_amount_usd AS DOUBLE)/NULLIF(CAST(expire_amount_usd AS DOUBLE),0) AS renew_7d_auto_amount_rate,
    CAST(renew_7d_auto_user_cnt AS DOUBLE)/NULLIF(CAST(expire_user_cnt AS DOUBLE),0) AS renew_7d_auto_user_rate,
    is_7d_closed,CAST(etl_time AS STRING) AS source_etl_time,COUNT(*) OVER() AS source_row_count
FROM ${RENEWAL_WAREHOUSE_TABLE}
WHERE p_date BETWEEN '${start.replaceAll('-','')}' AND '${end.replaceAll('-','')}'
  AND renew_stage='ALL' AND borderline_tag='ALL'
  ${scope}
ORDER BY period,platform_type,plan_tier,plan_cycle`;
}
