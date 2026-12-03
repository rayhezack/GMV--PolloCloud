--MaxCompute SQL
--********************************************************************--
-- 交易域订阅计费周期事实（一行 = 一个订阅的一个计费周期）
-- 目标表: dwd_pollo_transaction_subscription_period_dip（不带项目前缀：开发环境写 mc_dev，生产写 mc_prd）
-- 调度: 每日, ${p_date}=业务日; 每天按订阅拉链全量重算（周期是否续上会随新周期出现而变化）
--       依赖 dwd_pollo_transaction_subscription_version_zip（订阅状态版本 DWD; 11-12 R29 起不再直读业务订阅拉链） 全部分区、dwd_pollo_transaction_order_dip、dwd_pollo_transaction_order_snapshot_dip（11-05 加）、商品维当日分区
--
-- 续费分析的原子层（S2、S4）: 现行续费 DWS 只算到期后当日 / 7 日; 本表记录每个周期是否续上、隔几天续上,
--   任意 N 日续费率、续订客单价都能直接算。周期识别与现行续费 DWS 相同:
--   - 周期 = (subscription_id, 周期结束日 DATE(current_period_end)); 周期起点取该周期首个版本的 start_date（扣款 / 事件日）
--   - 本周期扣款 = 首个版本的 latest_transaction_id 关联支付事实（续费 DWS 现行做法）
--   - 下一周期 = 同订阅、周期结束日更晚的最早一个周期; renew_lag_days = 下一周期起点 - 本周期结束日
--   - 只取 custom_sub = 0（自定义订阅不计）; 是否试用周期看该周期内是否出现过 trialing
-- 分区 = 周期结束日（到期日 cohort）; 当前周期（尚未到期）也在表里, is_period_ended = 0。
-- 11-04 续订 cohort（DA 4.3, 本人 11-04 定口径）加 6 列, 供 ads_pollo_transaction_renewal_cohort_daily_dip:
--   is_expire_cohort 计入到期: 非试用周期, 且周期跑完（没有下一周期, 或下一周期出现日 >= 结束日 - 1 天）。提前 2 天以上出现下一周期
--     = 周期中途被接替（升级等）, 不算到期。容差 1 天: Apple 常在到期前 1 天扣款（10 月 iOS 到期前 1 天扣款的约是当天扣款的一半）;
--     现行续费 DWS 要求下一周期出现日 >= 结束日, 提前 1 天续上的周期既不算到期也不算续上。
--   renew_stage: 本周期及以前各周期扣款都不是 RENEW = FIRST 首续（到期的是开通单或开通后的变更单）, 否则 REPEAT。
--   expire_amount_usd 应续金额: 本周期扣款是套餐变更单（UPGRADE / CYCLE_RESET / DOWNGRADE, 实收是补差价）时用 SKU 标价 × 汇率,
--     标价或汇率为空用同订阅上一周期扣款实收兜底; 其余用本周期扣款实收; 本周期扣款关联不到订单（约 12%）时用同订阅最近一个之前、
--     再之后能关联上的周期实收。两种兜底都记 is_expire_price_fallback = 1。
--   next_charge_pay_type: 下一周期扣款支付类型（续上那一笔是自动扣费 / 升级 / 重置 / 降级）。
--   端 / 档位 / 周期: 本周期扣款关联不到订单（首个版本交易号为空, 或 Stripe 交易号在订单事实找不到）时,
--     改取同订阅最近一个之前、再之后能关联上的周期（同一订阅端不变）; 整个订阅都关联不上才是 UNKNOWN / NULL。11-04 起, 之前直接为 UNKNOWN / NULL。
--   user_next_new_sub_date: 同用户在本周期首次出现日及以后的第一笔有效实付新开订阅（NEW_SUB / RESUBSCRIBE, 不含本周期扣款）的支付日,
--     用于「没续上但 7 日内新开订阅」（取消后重订、跨端新开）。
-- 11-05 续上按有效实付判（文浩 11-05 审查续订 cohort 引出, 对账见 research/数仓重构/续订cohort_订单法与周期事实对账_2026-11-05.md）:
--   拉链只说明「周期推进了」, 不说明付了钱: Stripe 到期先开发票、推进周期, 扣款失败后取消或欠费, 原来把这种下一周期当成续上
--     （月付续订率被高估）, 没付成功的这期又进了分母。改为:
--   1. 有效实付订阅单（有效订单、金额 > 0、订阅类 pay_type）按订单累计快照 subscribe_id 归到同订阅的拉链周期:
--      交易号 = 周期首个版本交易号 / 付款日在 [周期出现日 - 1, 结束日 - 2] / 订单推算到期日与结束日相差 <= 2 天, 按此优先级取一个。
--      subscribe_id 为空（拉链 5 月开始前的老订阅）时取同渠道同客户ID之后最近、再之前最近一笔订单的 subscribe_id, 仍为空的不计。
--   2. 拉链里没有的已付费周期（归不到任何拉链周期的有效实付, 多为 5 月前开始、拉链没记全的周期）按订单补一行:
--      结束日 = 订单有效期止 + 1（DA 原文口径）, is_order_derived = 1, 其余拉链属性为空。
--   3. 下一周期 = 同订阅结束日更晚的第一个已付费周期; 续上日 next_period_event_date = 它的第一笔有效实付日, 续上类型 / 金额取这一笔。
--      is_expire_cohort 增加 is_paid_period = 1（没付成功的周期不算到期）。
--   4. 本周期扣款按交易号关联不到订单时, 改取本周期第一笔有效实付（端 / 档位 / 应续金额更全）。
-- 11-12 结果稳定（待办 44）: 周期内首个 / 最后一个版本原按版本生效日（只到天）取, 同一天多个版本时随机挑一个, 每次重跑有几十个周期
--   的状态、扣款等列不同; 改按版本更新时间（到秒）取。同一付款时间多笔订单时按付款记录 ID 定先后。
--
-- DDL:
-- CREATE TABLE IF NOT EXISTS dwd_pollo_transaction_subscription_period_dip (
--   subscription_id               STRING          COMMENT '订阅ID',
--   etl_time                      TIMESTAMP       COMMENT 'ETL写入时间',
--   period_end_date               DATE            COMMENT '周期结束日(到期日)',
--   user_id                       STRING          COMMENT '用户ID',
--   period_seq                    BIGINT          COMMENT '该订阅的第几个周期(按结束日排序, 从 1 起)',
--   period_start_time             DATETIME        COMMENT '周期开始时间(current_period_start)',
--   period_event_date             DATE            COMMENT '周期首次出现日(首个版本 start_date, 即扣款 / 续上的日子)',
--   is_trial_period               INT             COMMENT '1-是|0-否；周期内出现过 trialing',
--   last_status                   STRING          COMMENT '周期内最后一个版本的状态',
--   is_cancel_at_period_end       INT             COMMENT '1-是|0-否；周期内最后一个版本设置了到期取消',
--   charge_transaction_id         STRING          COMMENT '本周期扣款交易ID(首个版本 latest_transaction_id)',
--   charge_payment_id             STRING          COMMENT '本周期扣款支付记录ID',
--   charge_pay_type               STRING          COMMENT '本周期扣款支付类型(NEW_SUB/RESUBSCRIBE/RENEW/UPGRADE/CYCLE_RESET/DOWNGRADE…)',
--   charge_amount_usd             DECIMAL(38,18)  COMMENT '本周期扣款实收美元(规范: 缺汇率为NULL)',
--   price_id                      STRING          COMMENT '扣款对应商品价格ID',
--   platform_type                 STRING          COMMENT '扣款支付端: WEB|IOS|ANDROID|UNKNOWN(关联不到订单; 10-30 由 NULL 改); 11-04 起关联不到时取同订阅相邻周期',
--   plan_tier                     STRING          COMMENT '规范档位(商品维); 11-04 起关联不到时取同订阅相邻周期',
--   plan_cycle                    STRING          COMMENT '周期(商品维); 11-04 起关联不到时取同订阅相邻周期',
--   is_period_ended               INT             COMMENT '1-是|0-否；周期结束日 <= 业务日',
--   has_next_period               INT             COMMENT '1-是|0-否；有下一个已付费周期(续上了); 11-05 起只认有效实付',
--   next_period_event_date        DATE            COMMENT '下一个已付费周期的第一笔有效实付日(续上日); 11-05 前为拉链下一周期出现日',
--   renew_lag_days                BIGINT          COMMENT '续上间隔天数 = 下一周期出现日 - 本周期结束日(可为负: 提前续)',
--   next_charge_amount_usd        DECIMAL(38,18)  COMMENT '下一周期扣款实收美元(续订金额)',
--   next_charge_pay_type          STRING          COMMENT '下一周期扣款支付类型(RENEW/UPGRADE/CYCLE_RESET/DOWNGRADE…); 没有下一周期或关联不到订单为NULL; 11-04 新增',
--   is_expire_cohort              INT             COMMENT '1-是|0-否；计入到期(DA 4.3 分母): 非试用、已付费(11-05 加)周期, 且没有下一周期或下一周期出现日 >= 结束日 - 1 天(提前更多 = 中途被接替); 11-04 新增',
--   renew_stage                   STRING          COMMENT '续订阶段: FIRST 首续(本周期及以前扣款都不是 RENEW)|REPEAT 复续; 11-04 新增',
--   expire_amount_usd             DECIMAL(38,18)  COMMENT '应续金额美元: 变更单用 SKU 标价 × 汇率, 标价或汇率为空用同订阅上一周期实收兜底; 其余为本周期扣款实收, 关联不到订单用同订阅相邻周期实收; 整个订阅都关联不上为NULL; 11-04 新增',
--   is_expire_price_fallback      INT             COMMENT '1-是|0-否；应续金额用了兜底(变更单缺标价, 或本周期扣款关联不到订单); 11-04 新增',
--   user_next_new_sub_date        DATE            COMMENT '同用户本周期首次出现日及以后第一笔有效实付新开订阅(NEW_SUB/RESUBSCRIBE, 不含本周期扣款)的支付日; 没有为NULL; 11-04 新增',
--   is_paid_period                INT             COMMENT '1-是|0-否；本周期有有效实付(有效订单、金额 > 0 的订阅类付款归到本周期); 0 = 拉链推进了周期但没付成功(Stripe 发票未付后取消 / 欠费)或试用; 11-05 新增',
--   is_order_derived              INT             COMMENT '1-是|0-否；周期由订单推算(拉链里没有这期, 多为 2026-05 拉链开始前的老订阅): 结束日 = 订单有效期止 + 1; 11-05 新增',
--   first_paid_date               DATE            COMMENT '本周期第一笔有效实付的付款日; 没有为NULL; 11-05 新增'
-- )
-- COMMENT '交易域订阅计费周期事实: 一行=订阅x计费周期; 是否续上、隔几天续上、扣款与续订金额'
-- PARTITIONED BY (p_date STRING COMMENT '周期结束日 yyyymmdd')
-- LIFECYCLE 3650;
--********************************************************************--
SET odps.sql.hive.compatible = true
;
SET odps.sql.allow.fullscan = true
;

INSERT OVERWRITE TABLE dwd_pollo_transaction_subscription_period_dip PARTITION (p_date)
WITH v AS
(
    SELECT  subscription_id   -- 11-12 R29 改读订阅状态版本 DWD（正常订阅、ID 清洗只在那里）
            ,user_id
            ,DATE(period_end_time) AS pe
            ,CAST(period_start_time AS DATETIME) AS ps
            ,version_start_date AS start_date
            ,status
            ,cancel_at_period_end
            ,latest_transaction_id AS tx
            ,version_updated_time AS ut   -- 11-12 版本排序用（精确到秒; 同一周期内不重复）
    FROM    dwd_pollo_transaction_subscription_version_zip
    WHERE   end_date >= '19000101'
    AND     period_end_time IS NOT NULL
)
,zp AS
(   -- 拉链周期
    SELECT  subscription_id, pe
            ,MAX(user_id) AS user_id
            ,MIN(ps) AS period_start_time
            ,MIN(start_date) AS period_event_date
            ,MAX(IF(status = 'trialing',1,0)) AS is_trial_period
            ,MAX_BY(status,ut) AS last_status
            ,MAX_BY(IF(CAST(cancel_at_period_end AS STRING) IN ('true','1'),1,0),ut) AS is_cancel_at_period_end
            ,MIN_BY(tx,ut) AS tx
    FROM    v
    GROUP BY subscription_id, pe
)
,od0 AS
(   -- 11-05 有效实付订阅单（订单累计快照带 subscribe_id）
    SELECT  o.payment_id, o.transaction_id, o.user_id, o.gateway, o.customer, o.pay_time, o.pay_date, o.pay_type
            ,o.sub_period_end_date, s.subscribe_id
    FROM    dwd_pollo_transaction_order_dip o
    LEFT JOIN dwd_pollo_transaction_order_snapshot_dip s
    ON      o.payment_id = s.payment_id
    AND     s.p_date <= '${p_date}'
    WHERE   o.p_date <= '${p_date}'
    AND     o.is_valid_order = 1
    AND     o.is_paid_amount = 1
    AND     o.pay_type IN ('NEW_SUB','RESUBSCRIBE','RENEW','UPGRADE','CYCLE_RESET','DOWNGRADE')
    AND     o.sub_period_end_date IS NOT NULL
)
,od AS
(   -- 订阅ID为空（拉链 5 月前的老订阅）时取同渠道同客户ID之后最近一笔、再之前最近一笔的订阅ID
    SELECT  *
    FROM    (
                SELECT  payment_id, transaction_id, user_id, pay_time, pay_date, pay_type, sub_period_end_date
                        ,CASE WHEN subscribe_id IS NOT NULL OR customer IS NULL THEN subscribe_id
                              ELSE COALESCE(FIRST_VALUE(subscribe_id,true) OVER (PARTITION BY gateway, customer ORDER BY pay_time, payment_id ROWS BETWEEN 1 FOLLOWING AND UNBOUNDED FOLLOWING)
                                           ,LAST_VALUE(subscribe_id,true) OVER (PARTITION BY gateway, customer ORDER BY pay_time, payment_id ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING)) END AS sid
                FROM    od0
            ) t
    WHERE   sid IS NOT NULL
)
,asg AS
(   -- 每笔有效实付归到同订阅的一个拉链周期: 1 交易号 = 周期首个版本交易号, 2 付款日在 [周期出现日 - 1, 结束日 - 2], 3 订单推算到期日与结束日相差 <= 2 天
    SELECT  payment_id, subscription_id, pe
    FROM    (
                SELECT  o.payment_id, z.subscription_id, z.pe
                        ,ROW_NUMBER() OVER (PARTITION BY o.payment_id
                                            ORDER BY CASE WHEN o.transaction_id = z.tx THEN 1
                                                          WHEN o.pay_date BETWEEN DATEADD(DATE(z.period_event_date),-1,'dd') AND DATEADD(z.pe,-2,'dd') THEN 2
                                                          ELSE 3 END, z.pe) AS rn
                FROM    od o
                JOIN    zp z
                ON      o.sid = z.subscription_id
                WHERE   o.transaction_id = z.tx
                OR      o.pay_date BETWEEN DATEADD(DATE(z.period_event_date),-1,'dd') AND DATEADD(z.pe,-2,'dd')
                OR      (ABS(DATEDIFF(DATEADD(o.sub_period_end_date,1,'dd'),z.pe,'dd')) <= 2 AND o.pay_date < z.pe)
            ) t
    WHERE   rn = 1
)
,zpaid AS
(
    SELECT  a.subscription_id, a.pe, MIN(o.pay_date) AS first_paid_date, MIN_BY(o.payment_id,CONCAT(TO_CHAR(o.pay_time,'yyyymmddhhmiss'),o.payment_id)) AS first_paid_pid
    FROM    asg a
    JOIN    od o
    ON      a.payment_id = o.payment_id
    GROUP BY a.subscription_id, a.pe
)
,per AS
(   -- 拉链周期 + 拉链里没有的已付费周期（订单推算: 结束日 = 有效期止 + 1）
    SELECT  z.subscription_id, z.pe, z.user_id, z.period_start_time, z.period_event_date, z.is_trial_period, z.last_status
            ,z.is_cancel_at_period_end, z.tx, p.first_paid_date, p.first_paid_pid, 0 AS is_order_derived
    FROM    zp z
    LEFT JOIN zpaid p
    ON      z.subscription_id = p.subscription_id
    AND     z.pe = p.pe
    UNION ALL
    SELECT  o.sid AS subscription_id
            ,DATEADD(o.sub_period_end_date,1,'dd') AS pe
            ,MAX(o.user_id) AS user_id
            ,MIN(o.pay_time) AS period_start_time
            ,MIN(o.pay_date) AS period_event_date
            ,0 AS is_trial_period
            ,CAST(NULL AS STRING) AS last_status
            ,CAST(NULL AS INT) AS is_cancel_at_period_end
            ,MIN_BY(o.transaction_id,CONCAT(TO_CHAR(o.pay_time,'yyyymmddhhmiss'),o.payment_id)) AS tx
            ,MIN(o.pay_date) AS first_paid_date
            ,MIN_BY(o.payment_id,CONCAT(TO_CHAR(o.pay_time,'yyyymmddhhmiss'),o.payment_id)) AS first_paid_pid
            ,1 AS is_order_derived
    FROM    od o
    LEFT ANTI JOIN asg a
    ON      o.payment_id = a.payment_id
    GROUP BY o.sid, DATEADD(o.sub_period_end_date,1,'dd')
)
,seq AS
(
    SELECT  *
            ,ROW_NUMBER() OVER (PARTITION BY subscription_id ORDER BY pe) AS period_seq
            ,FIRST_VALUE(first_paid_date,true) OVER (PARTITION BY subscription_id ORDER BY pe ROWS BETWEEN 1 FOLLOWING AND UNBOUNDED FOLLOWING) AS next_paid_date
            ,FIRST_VALUE(first_paid_pid,true) OVER (PARTITION BY subscription_id ORDER BY pe ROWS BETWEEN 1 FOLLOWING AND UNBOUNDED FOLLOWING) AS next_paid_pid
    FROM    per
)
,pay AS
(
    SELECT  transaction_id, payment_id, pay_type, amount_received_usd, price_id, platform_type, list_price_usd
            ,ROW_NUMBER() OVER (PARTITION BY transaction_id ORDER BY pay_time DESC, payment_id DESC) AS rn
    FROM    (
                SELECT  transaction_id, payment_id, pay_type, amount_received_usd, price_id, UPPER(pay_platform) AS platform_type -- 10-21 字段改名, 取值不变
                        ,CAST(sku_list_price_original / 100.0 * fx_rate AS DECIMAL(38,18)) AS list_price_usd  -- 11-04 应续金额用
                        ,pay_time
                FROM    dwd_pollo_transaction_order_dip
                WHERE   p_date <= '${p_date}'
            ) t
)
,ns AS
(   -- 11-04 有效实付新开订阅（7 日内新开订阅用）
    SELECT  user_id, payment_id, pay_date
    FROM    dwd_pollo_transaction_order_dip
    WHERE   p_date <= '${p_date}'
    AND     pay_type IN ('NEW_SUB','RESUBSCRIBE')
    AND     is_paid_amount = 1
    AND     is_valid_order = 1
    AND     user_id IS NOT NULL
)
,b AS
(
SELECT  s.subscription_id
        ,CURRENT_TIMESTAMP() AS etl_time
        ,s.pe AS period_end_date
        ,s.user_id
        ,s.period_seq
        ,s.period_start_time
        ,DATE(s.period_event_date) AS period_event_date
        ,s.is_trial_period
        ,s.last_status
        ,s.is_cancel_at_period_end
        ,s.tx AS charge_transaction_id
        ,COALESCE(c.payment_id,f.payment_id) AS charge_payment_id
        ,COALESCE(c.pay_type,f.pay_type) AS charge_pay_type
        ,COALESCE(c.amount_received_usd,f.amount_received_usd) AS charge_amount_usd
        ,COALESCE(c.price_id,f.price_id) AS price_id
        ,COALESCE(c.platform_type,f.platform_type
                 ,LAST_VALUE(COALESCE(c.platform_type,f.platform_type),true) OVER (PARTITION BY s.subscription_id ORDER BY s.pe ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING)
                 ,FIRST_VALUE(COALESCE(c.platform_type,f.platform_type),true) OVER (PARTITION BY s.subscription_id ORDER BY s.pe ROWS BETWEEN 1 FOLLOWING AND UNBOUNDED FOLLOWING)
                 ,'UNKNOWN') AS platform_type   -- 10-30 枚举规范批次 1: 关联不到订单为 UNKNOWN; 11-04 起先取同订阅相邻周期
        ,COALESCE(pr.plan_tier
                 ,LAST_VALUE(pr.plan_tier,true) OVER (PARTITION BY s.subscription_id ORDER BY s.pe ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING)
                 ,FIRST_VALUE(pr.plan_tier,true) OVER (PARTITION BY s.subscription_id ORDER BY s.pe ROWS BETWEEN 1 FOLLOWING AND UNBOUNDED FOLLOWING)) AS plan_tier
        ,COALESCE(pr.plan_cycle
                 ,LAST_VALUE(pr.plan_cycle,true) OVER (PARTITION BY s.subscription_id ORDER BY s.pe ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING)
                 ,FIRST_VALUE(pr.plan_cycle,true) OVER (PARTITION BY s.subscription_id ORDER BY s.pe ROWS BETWEEN 1 FOLLOWING AND UNBOUNDED FOLLOWING)) AS plan_cycle
        ,IF(s.pe <= TO_DATE('${p_date}','yyyymmdd'),1,0) AS is_period_ended
        ,IF(s.next_paid_date IS NOT NULL,1,0) AS has_next_period
        ,s.next_paid_date AS next_period_event_date
        ,DATEDIFF(s.next_paid_date,s.pe,'dd') AS renew_lag_days
        ,n.amount_received_usd AS next_charge_amount_usd
        ,n.pay_type AS next_charge_pay_type
        ,IF(s.is_trial_period = 0 AND s.first_paid_date IS NOT NULL
            AND (s.next_paid_date IS NULL OR DATEDIFF(s.next_paid_date,s.pe,'dd') >= -1),1,0) AS is_expire_cohort
        ,IF(SUM(IF(COALESCE(c.pay_type,f.pay_type) = 'RENEW',1,0)) OVER (PARTITION BY s.subscription_id ORDER BY s.pe ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) = 0,'FIRST','REPEAT') AS renew_stage
        ,COALESCE(c.pay_type,f.pay_type) IN ('UPGRADE','CYCLE_RESET','DOWNGRADE') AS is_change
        ,COALESCE(c.list_price_usd,f.list_price_usd) AS list_price_usd
        ,COALESCE(c.amount_received_usd,f.amount_received_usd) AS own_charge_amount_usd
        ,LAST_VALUE(COALESCE(c.amount_received_usd,f.amount_received_usd),true) OVER (PARTITION BY s.subscription_id ORDER BY s.pe ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING) AS prev_charge_amount_usd
        ,FIRST_VALUE(COALESCE(c.amount_received_usd,f.amount_received_usd),true) OVER (PARTITION BY s.subscription_id ORDER BY s.pe ROWS BETWEEN 1 FOLLOWING AND UNBOUNDED FOLLOWING) AS later_charge_amount_usd
        ,IF(s.first_paid_date IS NOT NULL,1,0) AS is_paid_period
        ,s.is_order_derived
        ,s.first_paid_date
        ,TO_CHAR(s.pe,'yyyymmdd') AS p_date
FROM    seq s
LEFT JOIN (SELECT * FROM pay WHERE rn = 1) c
ON      s.tx = c.transaction_id
LEFT JOIN pay f
ON      s.first_paid_pid = f.payment_id
LEFT JOIN pay n
ON      s.next_paid_pid = n.payment_id
LEFT JOIN (
            SELECT  price_id, plan_tier, plan_cycle
            FROM    dim_pollo_transaction_product_dfp
            WHERE   p_date = '${p_date}'
        ) pr
ON      COALESCE(c.price_id,f.price_id) = pr.price_id
)
,nsd AS
(   -- 每个周期: 同用户本周期首次出现日及以后第一笔有效实付新开订阅
    SELECT  b.subscription_id, b.period_end_date, MIN(ns.pay_date) AS user_next_new_sub_date
    FROM    b
    JOIN    ns
    ON      b.user_id = ns.user_id
    AND     ns.pay_date >= b.period_event_date
    AND     ns.payment_id <> COALESCE(b.charge_payment_id,'')
    GROUP BY b.subscription_id, b.period_end_date
)
SELECT  b.subscription_id, b.etl_time, b.period_end_date, b.user_id, b.period_seq, b.period_start_time, b.period_event_date
        ,b.is_trial_period, b.last_status, b.is_cancel_at_period_end, b.charge_transaction_id, b.charge_payment_id, b.charge_pay_type
        ,b.charge_amount_usd, b.price_id, b.platform_type, b.plan_tier, b.plan_cycle, b.is_period_ended, b.has_next_period
        ,b.next_period_event_date, b.renew_lag_days, b.next_charge_amount_usd
        ,b.next_charge_pay_type
        ,b.is_expire_cohort
        ,b.renew_stage
        ,CAST(CASE WHEN b.is_change AND b.list_price_usd IS NOT NULL THEN b.list_price_usd
                   WHEN b.is_change THEN b.prev_charge_amount_usd
                   WHEN b.own_charge_amount_usd IS NOT NULL THEN b.own_charge_amount_usd
                   ELSE COALESCE(b.prev_charge_amount_usd,b.later_charge_amount_usd) END AS DECIMAL(38,18)) AS expire_amount_usd
        ,IF((b.is_change AND b.list_price_usd IS NULL) OR (NOT COALESCE(b.is_change,false) AND b.own_charge_amount_usd IS NULL
               AND COALESCE(b.prev_charge_amount_usd,b.later_charge_amount_usd) IS NOT NULL),1,0) AS is_expire_price_fallback
        ,x.user_next_new_sub_date
        ,b.is_paid_period
        ,b.is_order_derived
        ,b.first_paid_date
        ,b.p_date
FROM    b
LEFT JOIN nsd x
ON      b.subscription_id = x.subscription_id
AND     b.period_end_date = x.period_end_date
;
