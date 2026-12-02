-- 2026-10-31 投放基本量新旧表核验；只读，按生产表原始精度聚合。
-- old.register_users = 注册日 cohort_user_cnt；new.register_users = 投放日 reg_user_cnt_d0。
-- 二者人数不等价，不能把人数差当作投放基础量丢失。GMV 不在本次查询范围。
-- NULL 保留，不把缺失值当 0；scope 区分全端、分端、分端广告平台，不能混加不同 scope。
SET odps.sql.type.system.odps2 = true;
WITH raw AS (
    SELECT 'old' AS source, UPPER(source_end) AS platform, UPPER(ad_platform) AS ad_platform,
           cost_usd, impressions, clicks, install_cnt, cohort_user_cnt AS register_users,
           CAST(NULL AS BIGINT) AS register_users_d14,
           CAST(NULL AS BIGINT) AS register_users_d30,
           CAST(NULL AS BIGINT) AS register_users_all,
           CAST(etl_time AS STRING) AS etl_time
    FROM mc_prd.ads_pollo_ad_attribution_daily_dip
    WHERE p_date = '20261031' AND stat_date = DATE '2026-10-31'
      AND product_type = 'ALL' AND is_first_purchase = '汇总'
    UNION ALL
    SELECT 'new' AS source, UPPER(source_end) AS platform, UPPER(ad_platform) AS ad_platform,
           cost_usd, impressions, clicks, install_cnt, reg_user_cnt_d0 AS register_users,
           reg_user_cnt_d14 AS register_users_d14,
           reg_user_cnt_d30 AS register_users_d30,
           reg_user_cnt_all AS register_users_all,
           CAST(etl_time AS STRING) AS etl_time
    FROM mc_prd.ads_pollo_ad_attribution_delivery_daily_hip
    WHERE p_date = '20261031' AND stat_date = DATE '2026-10-31'
), by_platform AS (
    SELECT source, platform, ad_platform,
           COUNT(*) AS raw_rows,
           COUNT(cost_usd) AS cost_present_rows,
           COUNT(impressions) AS impressions_present_rows,
           COUNT(clicks) AS clicks_present_rows,
           COUNT(install_cnt) AS installs_present_rows,
           SUM(cost_usd) AS cost_usd,
           SUM(impressions) AS impressions,
           SUM(clicks) AS clicks,
           SUM(install_cnt) AS install_cnt,
           SUM(register_users) AS register_users,
           SUM(register_users_d14) AS register_users_d14,
           SUM(register_users_d30) AS register_users_d30,
           SUM(register_users_all) AS register_users_all,
           MIN(etl_time) AS min_etl_time, MAX(etl_time) AS max_etl_time
    FROM raw GROUP BY source, platform, ad_platform
)
SELECT source, 'ad_platform' AS scope, platform, ad_platform,
       raw_rows, cost_present_rows, impressions_present_rows, clicks_present_rows, installs_present_rows, cost_usd, impressions, clicks, install_cnt, register_users, register_users_d14, register_users_d30, register_users_all,
       min_etl_time, max_etl_time
FROM by_platform
UNION ALL
SELECT source, 'end_total' AS scope, platform, 'ALL' AS ad_platform,
       SUM(raw_rows) AS raw_rows,
       SUM(cost_present_rows) AS cost_present_rows,
       SUM(impressions_present_rows) AS impressions_present_rows,
       SUM(clicks_present_rows) AS clicks_present_rows,
       SUM(installs_present_rows) AS installs_present_rows,
       SUM(cost_usd) AS cost_usd,
       SUM(impressions) AS impressions,
       SUM(clicks) AS clicks,
       SUM(install_cnt) AS install_cnt,
       SUM(register_users) AS register_users,
       SUM(register_users_d14) AS register_users_d14,
       SUM(register_users_d30) AS register_users_d30,
       SUM(register_users_all) AS register_users_all,
       MIN(min_etl_time) AS min_etl_time, MAX(max_etl_time) AS max_etl_time
FROM by_platform GROUP BY source, platform
UNION ALL
SELECT source, 'all_total' AS scope, 'ALL' AS platform, 'ALL' AS ad_platform,
       SUM(raw_rows) AS raw_rows,
       SUM(cost_present_rows) AS cost_present_rows,
       SUM(impressions_present_rows) AS impressions_present_rows,
       SUM(clicks_present_rows) AS clicks_present_rows,
       SUM(installs_present_rows) AS installs_present_rows,
       SUM(cost_usd) AS cost_usd,
       SUM(impressions) AS impressions,
       SUM(clicks) AS clicks,
       SUM(install_cnt) AS install_cnt,
       SUM(register_users) AS register_users,
       SUM(register_users_d14) AS register_users_d14,
       SUM(register_users_d30) AS register_users_d30,
       SUM(register_users_all) AS register_users_all,
       MIN(min_etl_time) AS min_etl_time, MAX(max_etl_time) AS max_etl_time
FROM by_platform GROUP BY source
ORDER BY scope, platform, ad_platform, source;
