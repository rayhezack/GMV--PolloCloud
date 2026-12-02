-- 初步评审稿：输出当前 buildAdsSql 所需的 17 列；不执行任何写入。
-- 生产代码依据：bigdata_etl main@9aa4c704eb4cdfdfee48975059631dbc14f30ded。
-- 这是一版“改成投放日口径”的适配，不等价于原注册日 cohort。
-- 参数均为 yyyymmdd：start_date / end_date / as_of_date。
-- 评审示例：20261001 / 20261031 / 20261202；仅看单日时 start_date=end_date。
-- as_of_date 表示本次评审/读取日期，并不能读取该表的历史时点快照。
--
-- 必须先评审的假设：
-- 1. register_user_cnt 暂取 reg_user_cnt_d0，含义变成该投放日的 D0 注册人数。
--    GMV_DN 可能包含之后才注册的人。GMV_DN/D0注册是新的指标约定，
--    不能继续解释为“原注册日那批固定用户的人均收入”。
-- 2. 原看板 channel 实际表示广告平台，因此仍取 ad_platform；
--    新表自身 channel=SEM/信息流/汇总 不映射到该字段。
-- 3. 仅评估 2026 年起数据；2025 App 的收益缺失不能用 0 伪造，需另行设计。
-- 4. 完整投放日暂保守截到 T-2；成熟窗口也按这个完整日期判断，未成熟返回 NULL。
--    最终必须用上游真实完整水位替换纯日历假设，不能用 MAX(stat_date) 判断完整。
-- 5. cost/impressions/clicks 的 NULL 转 0 延续当前适配方式，仅是接口兼容；
--    上游缺失不等于真实 0，须先查看 02 中的缺失质量检查。
-- 6. 新表没有 product_type/is_first_purchase/match_level；不套用旧过滤条件，
--    APP 的 channel='汇总' 是正常维度值，不能当汇总行删除。
SET odps.sql.type.system.odps2 = true;

WITH aggregated AS (
    SELECT
        CAST(stat_date AS DATE) AS period,
        UPPER(ad_platform) AS channel,
        UPPER(country) AS country,
        UPPER(source_end) AS platform,
        SUM(COALESCE(cost_usd, 0)) AS cost_usd,
        SUM(COALESCE(impressions, 0)) AS impressions,
        SUM(COALESCE(clicks, 0)) AS clicks,
        SUM(COALESCE(reg_user_cnt_d0, 0)) AS register_user_cnt,
        SUM(gmv_usd_d0) AS gmv_d0,
        SUM(gmv_usd_d14) AS gmv_d14,
        SUM(gmv_usd_d30) AS gmv_d30,
        SUM(gmv_usd_d60) AS gmv_d60,
        SUM(gmv_usd_d90) AS gmv_d90,
        SUM(gmv_usd_d180) AS gmv_d180
    FROM mc_prd.ads_pollo_ad_attribution_delivery_daily_hip
    WHERE p_date BETWEEN '${start_date}' AND '${end_date}'
      AND p_date >= '20260101'
      AND p_date = TO_CHAR(stat_date, 'yyyymmdd')
      AND p_date <= TO_CHAR(
          DATEADD(TO_DATE('${as_of_date}', 'yyyymmdd'), -2, 'dd'), 'yyyymmdd'
      )
      AND source_end IN ('WEB', 'APP')
    -- 汇总掉新表 channel、language、device_type，恢复当前 D1 的四维主键。
    GROUP BY stat_date, UPPER(ad_platform), UPPER(country), UPPER(source_end)
), dated AS (
    SELECT
        a.*,
        CAST(DATEADD(
            CAST(period AS DATETIME),
            -CAST(PMOD(WEEKDAY(CAST(period AS DATETIME)) + 2, 7) AS BIGINT),
            'dd'
        ) AS DATE) AS week_start,
        CAST(DATEADD(TO_DATE('${as_of_date}', 'yyyymmdd'), -2, 'dd') AS DATE)
            AS complete_through
    FROM aggregated a
)
SELECT
    period,
    week_start,
    DATE_ADD(week_start, 6) AS week_end,
    channel,
    country,
    platform,
    cost_usd,
    impressions,
    clicks,
    register_user_cnt,
    gmv_d0,
    CASE WHEN DATE_ADD(period, 14) <= complete_through THEN gmv_d14 ELSE NULL END AS gmv_d14,
    CASE WHEN DATE_ADD(period, 30) <= complete_through THEN gmv_d30 ELSE NULL END AS gmv_d30,
    CASE WHEN DATE_ADD(period, 60) <= complete_through THEN gmv_d60 ELSE NULL END AS gmv_d60,
    CASE WHEN DATE_ADD(period, 90) <= complete_through THEN gmv_d90 ELSE NULL END AS gmv_d90,
    CASE WHEN DATE_ADD(period, 180) <= complete_through THEN gmv_d180 ELSE NULL END AS gmv_d180,
    COUNT(*) OVER () AS source_row_count
FROM dated;
