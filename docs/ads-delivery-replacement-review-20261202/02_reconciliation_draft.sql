-- 只读评审检查；未在生产数仓执行。
-- 与 01 使用同一组 start_date / end_date / as_of_date（yyyymmdd）。
-- 示例：20261001 / 20261031 / 20261202。
-- 执行前固定一组参数；先小范围，后扩到一个完整月及业务周边界。
SET odps.sql.type.system.odps2 = true;

-- A. 新旧表按日 × 端 × 广告平台对账。各自先聚合，再 FULL JOIN，防止多对多膨胀。
-- cost/impressions/clicks 是同日投放量；在共同覆盖平台内应核查到一致或解释差异。
-- 注册、GMV 的日期/归因起点不同：仅输出变化，不能设“必须相等”的验收门槛。
-- old_* 的 product_type/is_first_purchase 过滤只用于旧表。
WITH old_daily AS (
    SELECT CAST(stat_date AS DATE) AS period,
           UPPER(source_end) AS platform, UPPER(ad_platform) AS ad_platform,
           COUNT(*) AS old_source_rows,
           SUM(cost_usd) AS old_cost_usd,
           SUM(impressions) AS old_impressions, SUM(clicks) AS old_clicks,
           SUM(cohort_user_cnt) AS old_registration_cohort_users,
           SUM(gmv_usd_d0) AS old_registration_gmv_d0,
           SUM(gmv_usd_d30) AS old_registration_gmv_d30
    FROM mc_prd.ads_pollo_ad_attribution_daily_dip
    WHERE p_date BETWEEN '${start_date}' AND '${end_date}'
      AND p_date = TO_CHAR(stat_date, 'yyyymmdd')
      AND p_date >= '20260101'
      AND p_date <= TO_CHAR(DATEADD(TO_DATE('${as_of_date}', 'yyyymmdd'), -2, 'dd'), 'yyyymmdd')
      AND product_type = 'ALL' AND is_first_purchase = '汇总'
      AND source_end IN ('WEB', 'APP')
    GROUP BY stat_date, UPPER(source_end), UPPER(ad_platform)
), new_daily AS (
    SELECT CAST(stat_date AS DATE) AS period,
           UPPER(source_end) AS platform, UPPER(ad_platform) AS ad_platform,
           COUNT(*) AS new_source_rows,
           SUM(cost_usd) AS new_cost_usd,
           SUM(impressions) AS new_impressions, SUM(clicks) AS new_clicks,
           SUM(reg_user_cnt_d0) AS new_delivery_reg_d0,
           SUM(reg_user_cnt_d14) AS new_delivery_reg_d14,
           SUM(reg_user_cnt_d30) AS new_delivery_reg_d30,
           SUM(reg_user_cnt_all) AS new_delivery_reg_all,
           SUM(gmv_usd_d0) AS new_delivery_gmv_d0,
           SUM(gmv_usd_d30) AS new_delivery_gmv_d30,
           MIN(etl_time) AS new_min_etl_time, MAX(etl_time) AS new_max_etl_time
    FROM mc_prd.ads_pollo_ad_attribution_delivery_daily_hip
    WHERE p_date BETWEEN '${start_date}' AND '${end_date}'
      AND p_date = TO_CHAR(stat_date, 'yyyymmdd')
      AND p_date >= '20260101'
      AND p_date <= TO_CHAR(DATEADD(TO_DATE('${as_of_date}', 'yyyymmdd'), -2, 'dd'), 'yyyymmdd')
      AND source_end IN ('WEB', 'APP')
    GROUP BY stat_date, UPPER(source_end), UPPER(ad_platform)
)
SELECT
    COALESCE(o.period, n.period) AS period,
    COALESCE(o.platform, n.platform) AS platform,
    COALESCE(o.ad_platform, n.ad_platform) AS ad_platform,
    CASE WHEN o.old_source_rows IS NULL THEN 'new_only'
         WHEN n.new_source_rows IS NULL THEN 'old_only' ELSE 'both' END AS coverage,
    o.old_cost_usd, n.new_cost_usd,
    n.new_cost_usd - o.old_cost_usd AS cost_diff_usd,
    o.old_impressions, n.new_impressions,
    n.new_impressions - o.old_impressions AS impressions_diff,
    o.old_clicks, n.new_clicks, n.new_clicks - o.old_clicks AS clicks_diff,
    o.old_registration_cohort_users,
    n.new_delivery_reg_d0, n.new_delivery_reg_d14, n.new_delivery_reg_d30, n.new_delivery_reg_all,
    o.old_registration_gmv_d0, n.new_delivery_gmv_d0,
    CASE WHEN DATE_ADD(COALESCE(o.period, n.period), 30)
                   <= CAST(DATEADD(TO_DATE('${as_of_date}', 'yyyymmdd'), -2, 'dd') AS DATE)
         THEN o.old_registration_gmv_d30 ELSE NULL END AS old_mature_gmv_d30,
    CASE WHEN DATE_ADD(COALESCE(o.period, n.period), 30)
                   <= CAST(DATEADD(TO_DATE('${as_of_date}', 'yyyymmdd'), -2, 'dd') AS DATE)
         THEN n.new_delivery_gmv_d30 ELSE NULL END AS new_mature_gmv_d30,
    n.new_min_etl_time, n.new_max_etl_time
FROM old_daily o FULL OUTER JOIN new_daily n
  ON o.period = n.period AND o.platform = n.platform AND o.ad_platform = n.ad_platform
ORDER BY period, platform, ad_platform;

-- B. 新表分区/维度/NULL 检查，按端分别看；不能把缺失量默认判成真实 0。
-- cost_null_rows 单独出现不一定是异常：生产允许“有人无花费”的明细行。
-- 同理，Yahoo 的点击/展示缺失与真实 0 不同，需看平台级空值及展示方式。
SELECT source_end, ad_platform, COUNT(*) AS source_rows,
       MIN(stat_date) AS min_stat_date, MAX(stat_date) AS max_stat_date,
       MIN(etl_time) AS min_etl_time, MAX(etl_time) AS max_etl_time,
       SUM(CASE WHEN p_date <> TO_CHAR(stat_date, 'yyyymmdd') OR stat_date IS NULL THEN 1 ELSE 0 END) AS partition_date_mismatch,
       SUM(CASE WHEN NULLIF(TRIM(source_end), '') IS NULL
                       OR NULLIF(TRIM(ad_platform), '') IS NULL
                       OR NULLIF(TRIM(country), '') IS NULL THEN 1 ELSE 0 END) AS invalid_required_dimensions,
       SUM(CASE WHEN source_end NOT IN ('WEB', 'APP') THEN 1 ELSE 0 END) AS invalid_platform_rows,
       SUM(CASE WHEN cost_usd IS NULL THEN 1 ELSE 0 END) AS cost_null_rows,
       SUM(CASE WHEN impressions IS NULL THEN 1 ELSE 0 END) AS impressions_null_rows,
       SUM(CASE WHEN clicks IS NULL THEN 1 ELSE 0 END) AS clicks_null_rows,
       SUM(CASE WHEN reg_user_cnt_d0 IS NULL THEN 1 ELSE 0 END) AS reg_d0_null_rows,
       SUM(CASE WHEN gmv_usd_d0 IS NULL THEN 1 ELSE 0 END) AS gmv_d0_null_rows,
       SUM(CASE WHEN gmv_usd_d14 IS NULL OR gmv_usd_d30 IS NULL OR gmv_usd_d60 IS NULL
                       OR gmv_usd_d90 IS NULL OR gmv_usd_d180 IS NULL THEN 1 ELSE 0 END) AS horizon_gmv_null_rows,
       SUM(CASE WHEN cost_usd < 0 OR reg_user_cnt_d0 < 0 THEN 1 ELSE 0 END) AS negative_rows,
       SUM(CASE WHEN reg_user_cnt_d14 < reg_user_cnt_d0 OR reg_user_cnt_d30 < reg_user_cnt_d14
                       OR reg_user_cnt_all < reg_user_cnt_d30 THEN 1 ELSE 0 END) AS reg_window_order_violations
FROM mc_prd.ads_pollo_ad_attribution_delivery_daily_hip
WHERE p_date BETWEEN '${start_date}' AND '${end_date}'
  AND p_date >= '20260101'
  AND p_date <= TO_CHAR(DATEADD(TO_DATE('${as_of_date}', 'yyyymmdd'), -2, 'dd'), 'yyyymmdd')
GROUP BY source_end, ad_platform;

-- C. 检查新表七维粒度是否重复；有结果需阻止直接 SUM 后上线。
SELECT stat_date, source_end, channel, ad_platform, country, language, device_type,
       COUNT(*) AS duplicate_rows
FROM mc_prd.ads_pollo_ad_attribution_delivery_daily_hip
WHERE p_date BETWEEN '${start_date}' AND '${end_date}'
  AND p_date >= '20260101'
  AND p_date <= TO_CHAR(DATEADD(TO_DATE('${as_of_date}', 'yyyymmdd'), -2, 'dd'), 'yyyymmdd')
GROUP BY stat_date, source_end, channel, ad_platform, country, language, device_type
HAVING COUNT(*) > 1
LIMIT 100;
