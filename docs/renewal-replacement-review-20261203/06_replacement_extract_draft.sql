-- 只读抽取草案；验证日期为 2026-11-30，正式同步时替换 p_date 起止参数。
-- 按用户要求直接读取 7d 自动扣费，不以 is_7d_closed 过滤。
-- 关键：保留 ALL 汇总与明细切片；消费端选择匹配粒度，不能混合求和。
-- 整体：plan_tier='ALL' AND plan_cycle='ALL'。
-- 按档位：plan_tier<>'ALL' AND plan_cycle='ALL'。
-- 指定档位再拆周期：plan_tier=:tier AND plan_cycle<>'ALL'。
-- 全端/网页/App/iOS/安卓分别取 platform_type=ALL/WEB/APP/IOS/ANDROID。
-- 对应粒度缺行时返回缺失，不用其他汇总切片补零或相加制造人数。
SELECT
    CAST(stat_date AS STRING) AS period,
    CAST(
        CAST(DATEADD(
            CAST(stat_date AS DATETIME),
            -CAST(PMOD(WEEKDAY(CAST(stat_date AS DATETIME)) + 2, 7) AS BIGINT),
            'dd'
        ) AS DATE) AS STRING
    ) AS week_start,
    CAST(DATE_ADD(
        CAST(DATEADD(
            CAST(stat_date AS DATETIME),
            -CAST(PMOD(WEEKDAY(CAST(stat_date AS DATETIME)) + 2, 7) AS BIGINT),
            'dd'
        ) AS DATE), 6
    ) AS STRING) AS week_end,
    platform_type,
    plan_tier,
    plan_cycle,
    expire_user_cnt,
    expire_amount_usd,
    renew_7d_auto_user_cnt,
    renew_7d_auto_amount_usd,
    renew_7d_auto_user_cnt AS renew_user_cnt,
    renew_7d_auto_amount_usd AS renew_amount_usd,
    is_7d_closed,
    CAST(etl_time AS STRING) AS source_etl_time,
    COUNT(*) OVER() AS source_row_count
FROM mc_prd.ads_pollo_transaction_renewal_cohort_daily_dip
WHERE p_date BETWEEN '20261130' AND '20261130'
  AND renew_stage = 'ALL'
  AND borderline_tag = 'ALL'
ORDER BY period, platform_type, plan_tier, plan_cycle;
