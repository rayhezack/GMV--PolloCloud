--MaxCompute SQL
--********************************************************************--
-- 交易域订阅续费汇总（一行 = 到期日 × 订阅）
-- 目标表: dws_pollo_transaction_subscription_renewal_dip（不带项目前缀：开发环境写 mc_dev，生产写 mc_prd）
-- 调度: 每日, ${p_date}=业务日; 依赖 dwd_pollo_transaction_subscription_version_zip（订阅状态版本 DWD; 11-12 R29 起不再直读业务订阅拉链）、
--       dwd_pollo_transaction_order_dip（全部分区）、dim_pollo_transaction_product_dfp 当日分区、dim_pollo_user_account_dfp 当日分区
--
-- 取代 dws_pollo_transaction_user_renewal_cohort_dip（现行续费 DWS）。到期、续费判定逐行沿用现行逻辑:
--   到期: 拉链版本 custom_sub=0、status 不在 trialing/incomplete/incomplete_expired, 周期跑完(下一版本生效日 >= 周期结束日或无后继),
--         结束日落在 [p-7, p], 按 (订阅, 结束日) 取下一版本生效日最晚的一条;
--   续费: 到期后 [D, D+7] 内首个「结束日越过 D 的新周期」, 金额取该周期最新扣款交易的金额(同交易多条取最大)。
--   维度: 订阅最近一笔扣款(扣款日倒序、交易号倒序)的支付端、周期、档位。
-- 与现行的差别只在取数来源: 金额、支付端取支付事实, 周期、档位取商品维(规则相同, 见各表 SSOT 说明)。
-- 金额两种口径: 规范 renew_*_amount_usd 缺汇率为 NULL（汇总时按 0 计）; 旧口径 *_legacy 缺汇率按 1（现行）。
-- 重算窗口: 到期日 [p-7, p] 共 8 个分区; 到期日 D 的最终值由 p = D+7 的运行写入, 7 日窗口 [D, D+7] 含第 7 天。
--   11-13 修正两处: ① 到期日下界 DATE 与 DATETIME 比较当日不命中, 实际只重写 [p-6, p], 到期第 7 天的续费一直漏算（现行续费 DWS 同样如此）,
--   改为两边都转 DATE; ② 版本拉链过滤 end_date >= p-7 会漏掉「到期当天续费」的旧版本（其 end_date = 到期日前一天）, 到期日 p-7 只算出一部分订阅,
--   改为 end_date >= p-8。修正后 7 日续费比现行对照版略高, 已登记口径收口清单; 数据质量对照现行时到期日 p-7 的差异只记 WARN。
--
-- DDL:
-- CREATE TABLE IF NOT EXISTS dws_pollo_transaction_subscription_renewal_dip (
--   stat_date                          DATE            COMMENT '到期日(cohort 日 = 订阅周期真实结束日)',
--   etl_time                           TIMESTAMP       COMMENT 'ETL写入时间',
--   subscription_id                    STRING          COMMENT '订阅ID',
--   user_id                            STRING          COMMENT '用户ID',
--   platform_type                      STRING          COMMENT '支付端(最近一笔扣款): IOS|ANDROID|WEB|UNKNOWN; 无扣款记录为 UNKNOWN',
--   plan_cycle                         STRING          COMMENT '周期: ANNUAL|WEEKLY|MONTHLY|UNKNOWN',
--   plan_tier                          STRING          COMMENT '档位(规范, 续费规则): ADDON|ULTRA|PRO|LITE|FREE',
--   is_internal_account                INT             COMMENT '1-是|0-否；内部账号(账号维)',
--   is_renew_same_day                  INT             COMMENT '1-是|0-否；到期当日续费',
--   is_renew_7d                        INT             COMMENT '1-是|0-否；到期后 7 日内续费',
--   renew_same_day_amount_usd          DECIMAL(38,18)  COMMENT '当日续费金额美元(规范: 缺汇率按0计入)',
--   renew_7d_amount_usd                DECIMAL(38,18)  COMMENT '7日内续费金额美元(规范)',
--   renew_same_day_amount_usd_legacy   DECIMAL(38,18)  COMMENT '旧口径当日续费金额(缺汇率按1, 现行); 对账用, 切换后删除',
--   renew_7d_amount_usd_legacy         DECIMAL(38,18)  COMMENT '旧口径7日内续费金额(缺汇率按1, 现行); 对账用, 切换后删除'
-- )
-- COMMENT '交易域订阅续费汇总: 一行=到期日x订阅; 每日重算到期日[p-7,p]; 续费率统计唯一来源'
-- PARTITIONED BY (p_date STRING COMMENT '到期日 yyyymmdd')
-- ;
--********************************************************************--
SET odps.sql.hive.compatible = true
;
SET odps.sql.allow.fullscan = true
;

WITH zip_ver AS
(
    SELECT  subscription_id   -- 11-12 R29 改读订阅状态版本 DWD（正常订阅、ID 清洗只在那里）
            ,user_id
            ,DATE(period_end_time) AS pe_d
            ,LEAD(version_start_date) OVER (PARTITION BY subscription_id ORDER BY version_start_date) AS nx
    FROM    dwd_pollo_transaction_subscription_version_zip
    WHERE   status NOT IN ('trialing','incomplete','incomplete_expired')
    AND     user_id IS NOT NULL
    AND     end_date >= TO_CHAR(DATEADD(TO_DATE('${p_date}','yyyymmdd'),-8,'dd'),'yyyymmdd')   -- 11-13 多取 1 天: 到期当天续费的旧版本 end_date = 到期日前一天
)
,expire AS
(
    SELECT  subscription_id, user_id, cohort_d
    FROM    (
                SELECT  subscription_id, user_id, pe_d AS cohort_d
                        ,ROW_NUMBER() OVER (PARTITION BY subscription_id, pe_d ORDER BY nx DESC) AS rn
                FROM    zip_ver
                WHERE   (nx IS NULL OR nx >= pe_d)
                AND     pe_d BETWEEN CAST(DATEADD(TO_DATE('${p_date}','yyyymmdd'),-7,'dd') AS DATE) AND CAST(TO_DATE('${p_date}','yyyymmdd') AS DATE)   -- 11-13 两边转 DATE, 下界当日命中
            ) t
    WHERE   rn = 1
)
,pay AS
(
    -- 支付事实全部历史(镜像快照的永久替代): 交易 -> 扣款日、支付端、商品、两种美元金额
    SELECT  transaction_id
            ,p_date AS charge_ymd
            ,UPPER(pay_platform) AS platform_type -- 10-21 订单事实字段改名, 取值不变
            ,price_id
            ,amount_received_usd
            ,amount_received_usd_legacy
    FROM    dwd_pollo_transaction_order_dip
    WHERE   p_date <= '${p_date}'
    AND     NULLIF(TRIM(transaction_id),'') IS NOT NULL
)
,prod AS
(
    SELECT  price_id, plan_tier, plan_cycle
    FROM    dim_pollo_transaction_product_dfp
    WHERE   p_date = '${p_date}'
)
,sub_tx AS
(
    SELECT  DISTINCT subscription_id, latest_transaction_id AS tx_id
    FROM    dwd_pollo_transaction_subscription_version_zip
    WHERE   end_date >= TO_CHAR(DATEADD(TO_DATE('${p_date}','yyyymmdd'),-8,'dd'),'yyyymmdd')   -- 11-13 多取 1 天: 到期当天续费的旧版本 end_date = 到期日前一天
    AND     latest_transaction_id IS NOT NULL
)
,dim AS
(
    SELECT  subscription_id, platform_type, plan_cycle, plan_tier
    FROM    (
                SELECT  s.subscription_id
                        ,p.platform_type
                        ,COALESCE(pr.plan_cycle,'UNKNOWN') AS plan_cycle
                        ,COALESCE(pr.plan_tier,'PRO') AS plan_tier
                        ,ROW_NUMBER() OVER (PARTITION BY s.subscription_id ORDER BY p.charge_ymd DESC, s.tx_id DESC) AS rn
                FROM    sub_tx s
                JOIN    pay p
                ON      s.tx_id = p.transaction_id
                LEFT JOIN prod pr
                ON      p.price_id = pr.price_id
            ) t
    WHERE   rn = 1
)
,periods AS
(
    SELECT  v.subscription_id, v.evt_date, v.pe, p.amount_usd, p.amount_usd_legacy
    FROM    (
                SELECT  subscription_id
                        ,version_start_date AS evt_date
                        ,DATE(period_end_time) AS pe
                        ,latest_transaction_id AS tx
                        ,ROW_NUMBER() OVER (PARTITION BY subscription_id, DATE(period_end_time) ORDER BY version_start_date ASC) AS rn
                FROM    dwd_pollo_transaction_subscription_version_zip
                WHERE   end_date >= TO_CHAR(DATEADD(TO_DATE('${p_date}','yyyymmdd'),-8,'dd'),'yyyymmdd')   -- 11-13 多取 1 天: 到期当天续费的旧版本 end_date = 到期日前一天
            ) v
    LEFT JOIN (
                SELECT  transaction_id
                        ,MAX(amount_received_usd) AS amount_usd
                        ,MAX(amount_received_usd_legacy) AS amount_usd_legacy
                FROM    pay
                GROUP BY transaction_id
            ) p
    ON      v.tx = p.transaction_id
    WHERE   v.rn = 1
)
,renew AS
(
    SELECT  cohort_d, subscription_id, renew_d, amount_usd, amount_usd_legacy
    FROM    (
                SELECT  e.cohort_d, e.subscription_id, p.evt_date AS renew_d, p.amount_usd, p.amount_usd_legacy
                        ,ROW_NUMBER() OVER (PARTITION BY e.subscription_id, e.cohort_d ORDER BY p.evt_date ASC, p.pe ASC) AS rn
                FROM    expire e
                JOIN    periods p
                ON      e.subscription_id = p.subscription_id
                AND     p.pe > e.cohort_d
                AND     p.evt_date BETWEEN e.cohort_d AND CAST(DATEADD(e.cohort_d,7,'dd') AS DATE)
            ) t
    WHERE   rn = 1
)
,acct AS
(
    SELECT  user_id, is_internal_account
    FROM    dim_pollo_user_account_dfp
    WHERE   p_date = '${p_date}'
)
INSERT OVERWRITE TABLE dws_pollo_transaction_subscription_renewal_dip PARTITION (p_date)
SELECT  e.cohort_d AS stat_date
        ,CURRENT_TIMESTAMP() AS etl_time
        ,e.subscription_id
        ,e.user_id
        ,COALESCE(d.platform_type,'UNKNOWN') AS platform_type
        ,COALESCE(d.plan_cycle,'UNKNOWN') AS plan_cycle
        ,COALESCE(d.plan_tier,'PRO') AS plan_tier
        ,COALESCE(a.is_internal_account,0) AS is_internal_account
        ,IF(r.renew_d = e.cohort_d,1,0) AS is_renew_same_day
        ,IF(r.subscription_id IS NOT NULL,1,0) AS is_renew_7d
        ,CAST(IF(r.renew_d = e.cohort_d, COALESCE(r.amount_usd,0), 0) AS DECIMAL(38,18)) AS renew_same_day_amount_usd
        ,CAST(COALESCE(r.amount_usd,0) AS DECIMAL(38,18)) AS renew_7d_amount_usd
        ,CAST(IF(r.renew_d = e.cohort_d, COALESCE(r.amount_usd_legacy,0), 0) AS DECIMAL(38,18)) AS renew_same_day_amount_usd_legacy
        ,CAST(COALESCE(r.amount_usd_legacy,0) AS DECIMAL(38,18)) AS renew_7d_amount_usd_legacy
        ,TO_CHAR(e.cohort_d,'yyyymmdd') AS p_date
FROM    expire e
LEFT JOIN dim d
ON      e.subscription_id = d.subscription_id
LEFT JOIN renew r
ON      e.subscription_id = r.subscription_id
AND     e.cohort_d = r.cohort_d
LEFT JOIN acct a
ON      e.user_id = a.user_id
;
