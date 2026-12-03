--MaxCompute SQL
--********************************************************************--
-- 续费率 cohort 日报 ADS（新中间层版本）
-- 目标表: ads_pollo_renewal_cohort_dip（表名、表结构与生产现行完全相同；开发环境写 mc_dev 用于并行对账）
-- 调度: 每日, ${p_date}=业务日; 依赖 dws_pollo_transaction_subscription_renewal_dip（到期日 [p-7, p]）、
--       dws_pollo_creation_user_borderline_dfp（截至日 = 各到期日）
--       订单事实 dwd_pollo_transaction_order_dip（扣款日 [p-7, p]）、商品维 dim_pollo_transaction_product_dfp 当日分区、
--       mc_prd.dwd_pollo_transaction_subscription_status_zip（全部历史）; 分层例外: 当日续费用户直接读订单事实与拉链（11-13）
--
-- 与现行 pollo/02_数仓/ADS/经营看板/Sq_ads_pollo_renewal_cohort_dip.sql 的关系:
--   输出逻辑（端 / 周期映射、GROUPING SETS、APP 块、汇总字面量）逐行保持不变; 只换上游:
--   续费明细改读新续费汇总的旧口径金额列 *_legacy; 擦边改读擦边标签表 is_borderline_user
--   （截至各到期日累计; 10-28 起为宽口径「任务数 >= 6 且擦边占比 >= 30%」（10-23~10-27 曾为「擦边任务数 >= 6」））, 不再全量扫描内容安全日汇总。
--   切换到修正口径时只需把 *_legacy 换成规范列。
-- 11-12 起（看板切换 #54）写原表名, 取代现行 pollo/02_数仓/ADS 节点（现行改写 *_old 作对照, 约 12-03 下线）。
-- 11-13 补列 renew_day_user_cnt（当日续费用户数, 10-27 Ray 定; 现行节点已有、_rf 表没有, 切换时漏掉, 11-13 首跑因列数不符失败）:
--   订单事实里 pay_type = RENEW（11-24 前为 description_raw = subscription_cycle, 改后不含 Payinsider 主动重置, R35）且扣款日 = stat_date, 只算首次到期日 <= 扣款日的历史到期用户;
--   端取订单事实 pay_platform, 周期 / 档位取商品维; 只有续费扣款没有到期的维度组合会多出行, 原指标为 0。
--   历史到期用户按续费汇总同一到期规则直接从订阅拉链取全部历史（拉链 2024-11 起有周期结束日）。
--   与现行的差异: 现行取现行续费 DWS 分区（2026-04-25 起）, 漏掉只在 04-25 以前到期过的用户; 本版补上, 每天多 1~5 人,
--   扣款集合与维度归属与现行一致（11-05 ~ 11-12 逐人核对）。
--********************************************************************--
SET odps.sql.hive.compatible = true
;

INSERT OVERWRITE TABLE ads_pollo_renewal_cohort_dip PARTITION (p_date)
WITH renewal_raw AS
(
    SELECT  CAST(stat_date AS DATE) AS stat_date
            ,TO_CHAR(stat_date,'yyyymmdd') AS cohort_ymd
            ,CASE   WHEN platform_type = 'IOS' THEN 'IOS'
                    WHEN platform_type = 'ANDROID' THEN 'ANDROID'
                    WHEN platform_type = 'WEB' THEN 'WEB'
                    ELSE '未知'
            END AS platform_type
            ,IF(plan_cycle IS NULL OR TRIM(plan_cycle) = '' OR UPPER(plan_cycle) = 'UNKNOWN','未知',plan_cycle) AS plan_cycle
            ,plan_tier
            ,CAST(subscription_id AS STRING) AS subscription_id
            ,CAST(user_id AS STRING) AS user_id
            ,is_renew_same_day
            ,is_renew_7d
            ,renew_same_day_amount_usd_legacy AS renew_same_day_amount_usd
            ,renew_7d_amount_usd_legacy AS renew_7d_amount_usd
            ,'EXPIRE' AS row_kind
    FROM    dws_pollo_transaction_subscription_renewal_dip
    WHERE   p_date BETWEEN TO_CHAR(DATEADD(TO_DATE('${p_date}','yyyymmdd'),-7,'dd'),'yyyymmdd') AND '${p_date}'
)
,expire_hist AS
(
    -- 历史到期用户及首次到期日: 到期判定同续费汇总（拉链版本 custom_sub=0、排除试用 / 未完成, 周期跑完）, 不限窗口取全部历史
    -- （拉链 2026-04 底起有数, 与现行续费 DWS 起点一致）
    SELECT  user_id
            ,MIN(pe_d) AS first_expire_d
    FROM    (
                SELECT  user_id
                        ,DATE(current_period_end) AS pe_d
                        ,LEAD(start_date) OVER (PARTITION BY subscription_id ORDER BY start_date) AS nx
                FROM    mc_prd.dwd_pollo_transaction_subscription_status_zip
                WHERE   custom_sub = 0
                AND     status NOT IN ('trialing','incomplete','incomplete_expired')
                AND     NULLIF(TRIM(subscription_id),'') IS NOT NULL
                AND     NULLIF(TRIM(user_id),'') IS NOT NULL
                AND     end_date >= '19000101'      -- 拉链按版本结束日分区, 取全部历史
            ) z
    WHERE   (nx IS NULL OR nx >= pe_d)
    AND     pe_d <= CAST(TO_DATE('${p_date}','yyyymmdd') AS DATE)
    GROUP BY user_id
)
,renew_day_raw AS
(
    -- 当日续费: 订单事实里扣款日落窗口的周期续费扣款（pay_type = RENEW, 11-24 起不含 Payinsider 主动重置）, 不限定当日到期。
    -- 只算首次到期日 <= 扣款日的历史到期用户; 端取订单事实付费端, 周期 / 档位取商品维
    SELECT  DATE(o.pay_time) AS stat_date
            ,o.p_date AS cohort_ymd
            ,CASE   WHEN o.pay_platform IN ('IOS','ANDROID','WEB') THEN o.pay_platform ELSE '未知' END AS platform_type
            ,IF(pd.plan_cycle IS NULL OR pd.plan_cycle = 'UNKNOWN','未知',pd.plan_cycle) AS plan_cycle
            ,COALESCE(pd.plan_tier,'PRO') AS plan_tier
            ,CAST(NULL AS STRING) AS subscription_id
            ,o.user_id
            ,0 AS is_renew_same_day
            ,0 AS is_renew_7d
            ,CAST(0 AS DECIMAL(38,6)) AS renew_same_day_amount_usd
            ,CAST(0 AS DECIMAL(38,6)) AS renew_7d_amount_usd
            ,'RENEW_DAY' AS row_kind
    FROM    dwd_pollo_transaction_order_dip o
    JOIN    expire_hist h
    ON      o.user_id = h.user_id
    AND     h.first_expire_d <= DATE(o.pay_time)
    LEFT JOIN (
                SELECT  price_id, plan_tier, plan_cycle
                FROM    dim_pollo_transaction_product_dfp
                WHERE   p_date = '${p_date}'
            ) pd
    ON      o.price_id = pd.price_id
    WHERE   o.p_date BETWEEN TO_CHAR(DATEADD(TO_DATE('${p_date}','yyyymmdd'),-7,'dd'),'yyyymmdd') AND '${p_date}'
    AND     o.pay_type = 'RENEW'  -- 11-24 改读 pay_type（R35, 不含 Payinsider 主动重置）
)
,all_raw AS
(
    SELECT  * FROM renewal_raw
    UNION ALL
    SELECT  * FROM renew_day_raw
)
,base AS
(
    SELECT  r.stat_date
            ,r.cohort_ymd
            ,r.platform_type
            ,r.plan_cycle
            ,r.plan_tier
            ,r.subscription_id
            ,r.user_id
            ,r.is_renew_same_day
            ,r.is_renew_7d
            ,r.renew_same_day_amount_usd
            ,r.renew_7d_amount_usd
            ,r.row_kind
            ,IF(b.is_borderline_user = 1,'BORDERLINE_RAW','NON_BORDERLINE_RAW') AS borderline_tag
    FROM    all_raw r
    LEFT JOIN (
                SELECT  p_date, user_id, is_borderline_user
                FROM    dws_pollo_creation_user_borderline_dfp
                WHERE   p_date BETWEEN TO_CHAR(DATEADD(TO_DATE('${p_date}','yyyymmdd'),-7,'dd'),'yyyymmdd') AND '${p_date}'
            ) b
    ON      r.cohort_ymd = b.p_date
    AND     r.user_id = b.user_id
)
SELECT  TO_DATE(cohort_ymd,'yyyymmdd') AS stat_date
        ,CURRENT_TIMESTAMP() AS etl_time
        ,COALESCE(platform_type,'汇总') AS platform_type
        ,COALESCE(plan_cycle,'汇总') AS plan_cycle
        ,COALESCE(plan_tier,'汇总') AS plan_tier
        ,COUNT(DISTINCT subscription_id) AS expire_sub_cnt
        ,COUNT(DISTINCT IF(is_renew_same_day = 1,subscription_id,NULL)) AS renew_same_day_sub_cnt
        ,COUNT(DISTINCT IF(is_renew_7d = 1,subscription_id,NULL)) AS renew_7d_sub_cnt
        ,COUNT(DISTINCT IF(row_kind = 'EXPIRE',user_id,NULL)) AS expire_user_cnt
        ,COUNT(DISTINCT IF(is_renew_same_day = 1,user_id,NULL)) AS renew_same_day_user_cnt
        ,COUNT(DISTINCT IF(is_renew_7d = 1,user_id,NULL)) AS renew_7d_user_cnt
        ,SUM(renew_same_day_amount_usd) AS renew_same_day_amount_usd
        ,SUM(renew_7d_amount_usd) AS renew_7d_amount_usd
        ,COALESCE(borderline_tag,'汇总') AS borderline_tag
        ,COUNT(DISTINCT IF(row_kind = 'RENEW_DAY',user_id,NULL)) AS renew_day_user_cnt
        ,cohort_ymd AS p_date
FROM    base
GROUP BY cohort_ymd, platform_type, plan_cycle, plan_tier, borderline_tag
GROUPING SETS ((cohort_ymd)
              ,(cohort_ymd,platform_type)
              ,(cohort_ymd,plan_cycle)
              ,(cohort_ymd,plan_tier)
              ,(cohort_ymd,platform_type,plan_cycle)
              ,(cohort_ymd,platform_type,plan_tier)
              ,(cohort_ymd,plan_cycle,plan_tier)
              ,(cohort_ymd,platform_type,plan_cycle,plan_tier)
              ,(cohort_ymd,borderline_tag)
              ,(cohort_ymd,platform_type,borderline_tag)
              ,(cohort_ymd,plan_cycle,borderline_tag)
              ,(cohort_ymd,plan_tier,borderline_tag)
              ,(cohort_ymd,platform_type,plan_cycle,borderline_tag)
              ,(cohort_ymd,platform_type,plan_tier,borderline_tag)
              ,(cohort_ymd,plan_cycle,plan_tier,borderline_tag)
              ,(cohort_ymd,platform_type,plan_cycle,plan_tier,borderline_tag))
UNION ALL
SELECT  TO_DATE(cohort_ymd,'yyyymmdd') AS stat_date
        ,CURRENT_TIMESTAMP() AS etl_time
        ,'APP' AS platform_type
        ,COALESCE(plan_cycle,'汇总') AS plan_cycle
        ,COALESCE(plan_tier,'汇总') AS plan_tier
        ,COUNT(DISTINCT subscription_id) AS expire_sub_cnt
        ,COUNT(DISTINCT IF(is_renew_same_day = 1,subscription_id,NULL)) AS renew_same_day_sub_cnt
        ,COUNT(DISTINCT IF(is_renew_7d = 1,subscription_id,NULL)) AS renew_7d_sub_cnt
        ,COUNT(DISTINCT IF(row_kind = 'EXPIRE',user_id,NULL)) AS expire_user_cnt
        ,COUNT(DISTINCT IF(is_renew_same_day = 1,user_id,NULL)) AS renew_same_day_user_cnt
        ,COUNT(DISTINCT IF(is_renew_7d = 1,user_id,NULL)) AS renew_7d_user_cnt
        ,SUM(renew_same_day_amount_usd) AS renew_same_day_amount_usd
        ,SUM(renew_7d_amount_usd) AS renew_7d_amount_usd
        ,COALESCE(borderline_tag,'汇总') AS borderline_tag
        ,COUNT(DISTINCT IF(row_kind = 'RENEW_DAY',user_id,NULL)) AS renew_day_user_cnt
        ,cohort_ymd AS p_date
FROM    base
WHERE   platform_type IN ('IOS','ANDROID')
GROUP BY cohort_ymd, plan_cycle, plan_tier, borderline_tag
GROUPING SETS ((cohort_ymd)
              ,(cohort_ymd,plan_cycle)
              ,(cohort_ymd,plan_tier)
              ,(cohort_ymd,plan_cycle,plan_tier)
              ,(cohort_ymd,borderline_tag)
              ,(cohort_ymd,plan_cycle,borderline_tag)
              ,(cohort_ymd,plan_tier,borderline_tag)
              ,(cohort_ymd,plan_cycle,plan_tier,borderline_tag))
;
