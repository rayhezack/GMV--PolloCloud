-- 2026-10-31 当前看板四维键的投放基本量核验；NULL/缺行与数值差异分开。
WITH old_keys AS (
 SELECT UPPER(source_end) AS platform,UPPER(ad_platform) AS ad_platform,UPPER(country) AS country,
        COUNT(*) AS source_rows,SUM(cost_usd) AS cost_usd,SUM(impressions) AS impressions,
        SUM(clicks) AS clicks,SUM(install_cnt) AS install_cnt
 FROM mc_prd.ads_pollo_ad_attribution_daily_dip
 WHERE p_date='20261031' AND stat_date=DATE '2026-10-31'
   AND product_type='ALL' AND is_first_purchase='汇总'
 GROUP BY UPPER(source_end),UPPER(ad_platform),UPPER(country)
), new_keys AS (
 SELECT UPPER(source_end) AS platform,UPPER(ad_platform) AS ad_platform,UPPER(country) AS country,
        COUNT(*) AS source_rows,SUM(cost_usd) AS cost_usd,SUM(impressions) AS impressions,
        SUM(clicks) AS clicks,SUM(install_cnt) AS install_cnt
 FROM mc_prd.ads_pollo_ad_attribution_delivery_daily_hip
 WHERE p_date='20261031' AND stat_date=DATE '2026-10-31'
 GROUP BY UPPER(source_end),UPPER(ad_platform),UPPER(country)
), compared AS (
 SELECT COALESCE(o.platform,n.platform) AS platform,COALESCE(o.ad_platform,n.ad_platform) AS ad_platform,
        COALESCE(o.country,n.country) AS country,o.source_rows AS old_rows,n.source_rows AS new_rows,
        COALESCE(n.cost_usd,0)-COALESCE(o.cost_usd,0) AS cost_diff,
        COALESCE(n.impressions,0)-COALESCE(o.impressions,0) AS impressions_diff,
        COALESCE(n.clicks,0)-COALESCE(o.clicks,0) AS clicks_diff,
        COALESCE(n.install_cnt,0)-COALESCE(o.install_cnt,0) AS install_diff,
        CASE WHEN (o.cost_usd IS NULL AND n.cost_usd IS NOT NULL)
                    OR (o.cost_usd IS NOT NULL AND n.cost_usd IS NULL) THEN 1 ELSE 0 END AS cost_missing_state_diff,
        CASE WHEN (o.impressions IS NULL AND n.impressions IS NOT NULL)
                    OR (o.impressions IS NOT NULL AND n.impressions IS NULL) THEN 1 ELSE 0 END AS impressions_missing_state_diff,
        CASE WHEN (o.clicks IS NULL AND n.clicks IS NOT NULL)
                    OR (o.clicks IS NOT NULL AND n.clicks IS NULL) THEN 1 ELSE 0 END AS clicks_missing_state_diff,
        CASE WHEN (o.install_cnt IS NULL AND n.install_cnt IS NOT NULL)
                    OR (o.install_cnt IS NOT NULL AND n.install_cnt IS NULL) THEN 1 ELSE 0 END AS install_missing_state_diff
 FROM old_keys o FULL OUTER JOIN new_keys n
   ON o.platform=n.platform AND o.ad_platform=n.ad_platform AND o.country=n.country
)
SELECT platform,ad_platform,COUNT(*) AS union_keys,
       SUM(CASE WHEN old_rows IS NOT NULL THEN 1 ELSE 0 END) AS old_keys,
       SUM(CASE WHEN new_rows IS NOT NULL THEN 1 ELSE 0 END) AS new_keys,
       SUM(CASE WHEN old_rows IS NULL THEN 1 ELSE 0 END) AS new_only_keys,
       SUM(CASE WHEN new_rows IS NULL THEN 1 ELSE 0 END) AS old_only_keys,
       SUM(CASE WHEN cost_diff<>0 THEN 1 ELSE 0 END) AS cost_mismatch_keys,
       SUM(CASE WHEN impressions_diff<>0 THEN 1 ELSE 0 END) AS impressions_mismatch_keys,
       SUM(CASE WHEN clicks_diff<>0 THEN 1 ELSE 0 END) AS clicks_mismatch_keys,
       SUM(CASE WHEN install_diff<>0 THEN 1 ELSE 0 END) AS installs_mismatch_keys,
       SUM(ABS(cost_diff)) AS sum_abs_cost_diff,
       SUM(ABS(impressions_diff)) AS sum_abs_impressions_diff,
       SUM(ABS(clicks_diff)) AS sum_abs_clicks_diff,
       SUM(ABS(install_diff)) AS sum_abs_install_diff,
       SUM(cost_missing_state_diff) AS cost_missing_state_diffs,
       SUM(impressions_missing_state_diff) AS impressions_missing_state_diffs,
       SUM(clicks_missing_state_diff) AS clicks_missing_state_diffs,
       SUM(install_missing_state_diff) AS install_missing_state_diffs
FROM compared GROUP BY platform,ad_platform
ORDER BY platform,ad_platform;
