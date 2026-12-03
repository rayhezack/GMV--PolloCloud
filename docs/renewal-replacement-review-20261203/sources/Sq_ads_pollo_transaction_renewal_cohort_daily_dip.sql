--MaxCompute SQL
--********************************************************************--
-- 交易域续订 cohort 日报（DA 4.3 续订 / 续费, 11-03 新增; 一行 = 到期日 × 端 × 周期 × 档位 × 续订阶段 × 擦边, 各维度含汇总行）
-- 目标表: ads_pollo_transaction_renewal_cohort_daily_dip（不带项目前缀：开发环境写 mc_dev，生产写 mc_prd）
-- 调度: 每日, ${p_date}=业务日, ${lookback_days}=39（日常, 重写近 40 个到期日）/ 9999（历史初始化）;
--       依赖 dwd_pollo_transaction_subscription_period_dip（当日全量重算）、dws_pollo_creation_user_borderline_dfp、dim_pollo_user_account_dfp 当日分区
-- 分层例外: 读 DWD 订阅计费周期事实。该表已是一行 = 订阅 × 周期的原子层, 到期、续上、续上类型都在上面, 再建同粒度 DWS 只是复制一份。
--
-- 口径（与 DA 4.3 一致; 本人 11-04 定细节, 记录在 research/数仓重构/DA续订续费_需求对照与方案_2026-11-04.md 第五节）:
--   1. 到期: 周期事实 is_expire_cohort = 1, 即非试用、有有效实付的周期, 且没有被提前（早于到期日 - 1 天）接替; 到期日 <= 业务日。
--      到期日 stat_date = 订阅真实周期结束日（= 实际下次扣款日; 拉链缺的周期用订单有效期止 + 1）。
--   2. 续订: 同订阅下一个已付费周期, 第一笔有效实付是 RENEW / UPGRADE / CYCLE_RESET / DOWNGRADE; 没付成功的不算（DA「下一笔有效实付」）。
--      同订阅下一周期是 NEW_SUB / RESUBSCRIBE（Apple 取消后同一订阅重订）不算续订, 记入 7 日内新开订阅。
--   3. 窗口（容差 1 天）: 当日 [到期日 - 1, 到期日]; 7 日 [到期日 - 1, 到期日 + 7]; 到期月 [到期日 - 1, 到期月月底]。is_7d_closed = 到期日 + 7 <= 业务日。
--   4. 7 日内新开订阅: 7 日内没续订, 且同用户在本周期首次出现日至到期日 + 7 有有效实付新开订阅（含跨端）。
--   5. 金额: 应续 = 周期事实 expire_amount_usd（变更单用 SKU 标价, 缺标价用上一周期实收兜底）; 续费 = 下一周期扣款实收。
--   6. 维度: 端 = 本周期扣款端 WEB / IOS / ANDROID / UNKNOWN, 另出 APP（IOS + ANDROID, 用户去重）; 周期 / 档位取商品维;
--      擦边 = 擦边标签表截至到期日（标签表只保留 35 天, 更早取最早可用分区）; 各维度汇总行写 ALL。
--      码值按码表 dim_pollo_common_enum_nfn, 每个码值列后附中文展示名 *_name（表尾 5 列, 11-05 起）。
--   7. 剔除内部账号（账号维两套规则任一命中）。
--   8. 数据从到期日 2026-05-26 起: 订阅状态拉链和订单的订阅 ID 关联此前不全。
-- 与现行续费看板 ads_pollo_renewal_cohort_dip 的差异: 现行窗口 [到期日, 到期日 + 6]、无容差（Apple 提前 1 天续上的周期两边都不计）、
--   把 Stripe 扣款失败的周期当成续上（新表 Web 续订率会更低）、不剔内部账号、无续订阶段 / 应续金额 / 拆解列。
-- 变更记录:
--   2026-11-04 初版。
--   2026-11-05 文浩审查: 起点早于 05-26 的年付 7 日续订率异常偏高（周期 / 端只能从「后一周期」补, 只有续上的才补得出; Stripe 扣款失败被当成续上,
--     月付续订率被高估）。周期事实改为续上只认有效实付、拉链缺的已付费周期按订单补齐; 当天临时加的「周期起点 >= 05-26」过滤已去掉。
--     修正后各周期续订率回到合理区间（数值见飞书版交付说明）。对账见 research/数仓重构/续订cohort_订单法与周期事实对账_2026-11-05.md。
--   2026-11-05 按枚举码表规范补 *_name 展示名 5 列, 码表登记 PLAN_CYCLE / PLAN_TIER / RENEW_STAGE / BORDERLINE_TAG; 文件头整理。
--   2026-11-23 按 DA 4.3 字段表 11-23 新增自动扣费续订 5 列(加在表尾): 当日自动扣费订阅 / 用户 / 金额, 7 日自动扣费用户 / 金额;
--     续上那一笔 pay_type = RENEW, 窗口同当日 / 7 日续订。只出分子, 自动续订率由 DA 自己算。
--   2026-11-24 与大盘自动续费对账口径（本人 11-24 定, 见 research/数仓重构/续订cohort_自动续订口径与大盘对账_2026-11-24.md）:
--     大盘 = 支付类型日汇总 dws_pollo_transaction_pay_type_daily_dip 按付款日汇总全部 RENEW; 本表按到期日, 只算续上那一笔。
--     恒等式: 本表到期日 D 的当日自动扣费金额 = 付款日 D 且到期日 D 的 RENEW + 付款日 D-1 提前 1 天续上的 RENEW（逐日对平到分）。
--     大盘多出的部分: 到期后才续上（1~7 天在 7 日列, 8 天以上两列都不计）、提前 2 天以上续上（上一期被中途接替, 不算到期）、
--     周期内额外扣款（不是本周期第一笔）, 后两类不计入当日自动续订。
--     同日起订单事实把 Payinsider 主动重置订阅周期从 RENEW 改记 CYCLE_RESET（R35, 历史回刷到 2025-12-11）, 大盘与本表的 RENEW 都不再含它。
--
-- DDL:
-- CREATE TABLE IF NOT EXISTS ads_pollo_transaction_renewal_cohort_daily_dip (
--   stat_date                     DATE            COMMENT '到期日(订阅周期真实结束日, cohort 基准日)',
--   etl_time                      TIMESTAMP       COMMENT 'ETL写入时间',
--   platform_type                 STRING          COMMENT '付费端(本周期扣款端): WEB|IOS|ANDROID|UNKNOWN|APP(IOS+ANDROID)|ALL 汇总',
--   plan_cycle                    STRING          COMMENT '套餐周期(商品维): WEEKLY|MONTHLY|ANNUAL|UNKNOWN|ALL',
--   plan_tier                     STRING          COMMENT '套餐档位(商品维): ULTRA|PRO|LITE 等|UNKNOWN|ALL',
--   renew_stage                   STRING          COMMENT '续订阶段: FIRST 首续(此前没有自动扣费续订)|REPEAT 复续|ALL',
--   borderline_tag                STRING          COMMENT '擦边: BORDERLINE_RAW|NON_BORDERLINE_RAW|ALL(擦边标签表宽口径, 截至到期日)',
--   expire_sub_cnt                BIGINT          COMMENT '到期订阅数(续订率分母; 周期中途被接替的、没付成功的不算)',
--   expire_user_cnt               BIGINT          COMMENT '到期用户数',
--   expire_amount_usd             DECIMAL(18,4)   COMMENT '应续金额美元(变更单用 SKU 标价, 缺标价用上一周期实收兜底)',
--   renew_same_day_sub_cnt        BIGINT          COMMENT '当日续订订阅数: 下一周期在[到期日-1, 到期日]出现',
--   renew_same_day_user_cnt       BIGINT          COMMENT '当日续订用户数',
--   renew_same_day_amount_usd     DECIMAL(18,4)   COMMENT '当日续费金额美元(下一周期扣款实收)',
--   renew_7d_sub_cnt              BIGINT          COMMENT '7日续订订阅数: 下一周期在[到期日-1, 到期日+7]出现; 只看 is_7d_closed = 1',
--   renew_7d_user_cnt             BIGINT          COMMENT '7日续订用户数',
--   renew_7d_amount_usd           DECIMAL(18,4)   COMMENT '7日续费金额美元',
--   renew_7d_auto_sub_cnt         BIGINT          COMMENT '7日续订中续上那一笔是自动扣费(RENEW)',
--   renew_7d_upgrade_sub_cnt      BIGINT          COMMENT '7日续订中续上那一笔是升级(UPGRADE)',
--   renew_7d_reset_sub_cnt        BIGINT          COMMENT '7日续订中续上那一笔是重置订阅周期(CYCLE_RESET)',
--   renew_7d_downgrade_sub_cnt    BIGINT          COMMENT '7日续订中续上那一笔是降级(DOWNGRADE); 四项之和 = renew_7d_sub_cnt',
--   resub_7d_sub_cnt              BIGINT          COMMENT '7日内新开订阅: 7日内没续订, 但用户在本周期内至到期日+7 新开了订阅(NEW_SUB/RESUBSCRIBE); + renew_7d_sub_cnt = 用户层面 7 日留存',
--   renew_month_sub_cnt           BIGINT          COMMENT '到期月内续订订阅数: 下一周期在[到期日-1, 到期月月底]出现',
--   renew_month_user_cnt          BIGINT          COMMENT '到期月内续订用户数',
--   renew_month_amount_usd        DECIMAL(18,4)   COMMENT '到期月内续费金额美元',
--   price_fallback_sub_cnt        BIGINT          COMMENT '应续金额用了兜底的到期订阅数(变更单缺标价, 或本周期没有扣款金额; 大时金额续费率谨慎看)',
--   is_7d_closed                  INT             COMMENT '1-是|0-否；7日指标已定格(到期日+7 <= 业务日)',
--   platform_type_name            STRING          COMMENT '付费端展示名(码表 PLATFORM / PLATFORM_GROUP): 网页|iOS|安卓|App|未知|汇总; 11-05 新增',
--   plan_cycle_name               STRING          COMMENT '套餐周期展示名(码表 PLAN_CYCLE): 周付|月付|年付|未知|汇总; 11-05 新增',
--   plan_tier_name                STRING          COMMENT '套餐档位展示名(码表 PLAN_TIER): Lite|Pro|Ultra|未知|汇总 等; 11-05 新增',
--   renew_stage_name              STRING          COMMENT '续订阶段展示名(码表 RENEW_STAGE): 首续|复续|汇总; 11-05 新增',
--   borderline_tag_name           STRING          COMMENT '擦边展示名(码表 BORDERLINE_TAG): 擦边用户|非擦边用户|汇总; 11-05 新增',
--   renew_same_day_auto_sub_cnt   BIGINT          COMMENT '当日自动扣费续订订阅数: 当日续订里, 续上那一笔是自动扣费(RENEW); 11-23 新增',
--   renew_same_day_auto_user_cnt  BIGINT          COMMENT '当日自动扣费续订用户数; 11-23 新增',
--   renew_same_day_auto_amount_usd DECIMAL(18,4)  COMMENT '当日自动扣费金额美元(续上那一笔实收); 11-23 新增',
--   renew_7d_auto_user_cnt        BIGINT          COMMENT '7日自动扣费续订用户数(订阅数见 renew_7d_auto_sub_cnt); 只看 is_7d_closed = 1; 11-23 新增',
--   renew_7d_auto_amount_usd      DECIMAL(18,4)   COMMENT '7日自动扣费金额美元(续上那一笔实收); 11-23 新增'
-- )
-- COMMENT '交易域续订 cohort 日报(DA 4.3): 到期日x端x周期x档位x续订阶段x擦边; 每日重写近 40 个到期日'
-- PARTITIONED BY (p_date STRING COMMENT '到期日 yyyymmdd')
-- LIFECYCLE 36500;
--********************************************************************--
SET odps.sql.hive.compatible = true
;

INSERT OVERWRITE TABLE ads_pollo_transaction_renewal_cohort_daily_dip PARTITION (p_date)
WITH per AS
(
    SELECT  p.subscription_id
            ,p.user_id
            ,p.period_end_date AS stat_date
            ,p.p_date AS stat_ymd
            ,COALESCE(p.platform_type,'UNKNOWN') AS platform_type
            ,COALESCE(p.plan_cycle,'UNKNOWN') AS plan_cycle
            ,COALESCE(p.plan_tier,'UNKNOWN') AS plan_tier
            ,p.renew_stage
            ,p.expire_amount_usd
            ,p.is_expire_price_fallback
            ,p.next_charge_amount_usd
            ,IF(p.has_next_period = 1 AND p.next_charge_pay_type IN ('RENEW','UPGRADE','CYCLE_RESET','DOWNGRADE'),1,0) AS is_renew  -- 11-05 下一周期必有有效实付, 不再把关联不到订单的当自动扣费
            ,p.next_charge_pay_type AS renew_type
            ,p.renew_lag_days
            ,p.next_period_event_date
            ,p.user_next_new_sub_date
    FROM    dwd_pollo_transaction_subscription_period_dip p
    WHERE   p.p_date BETWEEN TO_CHAR(DATEADD(TO_DATE('${p_date}','yyyymmdd'),-${lookback_days},'dd'),'yyyymmdd') AND '${p_date}'
    AND     p.is_expire_cohort = 1
    AND     p.p_date >= '20260526'  -- 订阅状态拉链和订单订阅ID 05-26 前续上记录不全, 更早的到期日不出
)
,acct AS
(
    SELECT  user_id
    FROM    dim_pollo_user_account_dfp
    WHERE   p_date = '${p_date}'
    AND     (is_internal_account = 1 OR is_internal_user_da = 1)
)
,bmin AS
(   -- 擦边标签表最早可用分区（生产保留 35 天）
    SELECT  MIN(p_date) AS min_ymd
    FROM    dws_pollo_creation_user_borderline_dfp
    WHERE   p_date BETWEEN TO_CHAR(DATEADD(TO_DATE('${p_date}','yyyymmdd'),-${lookback_days},'dd'),'yyyymmdd') AND '${p_date}'
)
,bl AS
(
    SELECT  p_date, user_id, is_borderline_user
    FROM    dws_pollo_creation_user_borderline_dfp
    WHERE   p_date BETWEEN TO_CHAR(DATEADD(TO_DATE('${p_date}','yyyymmdd'),-${lookback_days},'dd'),'yyyymmdd') AND '${p_date}'
)
,base AS
(
    SELECT  r.*
            ,IF(r.is_renew = 1 AND r.renew_lag_days <= 0,1,0) AS is_renew_same_day
            ,IF(r.is_renew = 1 AND r.renew_lag_days <= 7,1,0) AS is_renew_7d
            ,IF(r.is_renew = 1 AND r.next_period_event_date <= LAST_DAY(r.stat_date),1,0) AS is_renew_month
            ,IF(NOT (r.is_renew = 1 AND r.renew_lag_days <= 7) AND r.user_next_new_sub_date <= DATEADD(r.stat_date,7,'dd'),1,0) AS is_resub_7d
            ,IF(DATEADD(r.stat_date,7,'dd') <= TO_DATE('${p_date}','yyyymmdd'),1,0) AS is_7d_closed
            ,IF(b.is_borderline_user = 1,'BORDERLINE_RAW','NON_BORDERLINE_RAW') AS borderline_tag
    FROM    (
                SELECT  /*+ MAPJOIN(m) */ per.*, GREATEST(per.stat_ymd, m.min_ymd) AS bl_ymd
                FROM    per
                CROSS JOIN bmin m
                LEFT ANTI JOIN acct a
                ON      per.user_id = a.user_id
            ) r
    LEFT JOIN bl b
    ON      r.bl_ymd = b.p_date
    AND     r.user_id = b.user_id
)
,agg AS
(
SELECT  TO_DATE(stat_ymd,'yyyymmdd') AS stat_date
        ,CURRENT_TIMESTAMP() AS etl_time
        ,COALESCE(platform_type,'ALL') AS platform_type
        ,COALESCE(plan_cycle,'ALL') AS plan_cycle
        ,COALESCE(plan_tier,'ALL') AS plan_tier
        ,COALESCE(renew_stage,'ALL') AS renew_stage
        ,COALESCE(borderline_tag,'ALL') AS borderline_tag
        ,COUNT(DISTINCT subscription_id) AS expire_sub_cnt
        ,COUNT(DISTINCT user_id) AS expire_user_cnt
        ,CAST(SUM(COALESCE(expire_amount_usd,0)) AS DECIMAL(18,4)) AS expire_amount_usd
        ,COUNT(DISTINCT IF(is_renew_same_day = 1,subscription_id,NULL)) AS renew_same_day_sub_cnt
        ,COUNT(DISTINCT IF(is_renew_same_day = 1,user_id,NULL)) AS renew_same_day_user_cnt
        ,CAST(SUM(IF(is_renew_same_day = 1,COALESCE(next_charge_amount_usd,0),0)) AS DECIMAL(18,4)) AS renew_same_day_amount_usd
        ,COUNT(DISTINCT IF(is_renew_7d = 1,subscription_id,NULL)) AS renew_7d_sub_cnt
        ,COUNT(DISTINCT IF(is_renew_7d = 1,user_id,NULL)) AS renew_7d_user_cnt
        ,CAST(SUM(IF(is_renew_7d = 1,COALESCE(next_charge_amount_usd,0),0)) AS DECIMAL(18,4)) AS renew_7d_amount_usd
        ,COUNT(DISTINCT IF(is_renew_7d = 1 AND renew_type = 'RENEW',subscription_id,NULL)) AS renew_7d_auto_sub_cnt
        ,COUNT(DISTINCT IF(is_renew_7d = 1 AND renew_type = 'UPGRADE',subscription_id,NULL)) AS renew_7d_upgrade_sub_cnt
        ,COUNT(DISTINCT IF(is_renew_7d = 1 AND renew_type = 'CYCLE_RESET',subscription_id,NULL)) AS renew_7d_reset_sub_cnt
        ,COUNT(DISTINCT IF(is_renew_7d = 1 AND renew_type = 'DOWNGRADE',subscription_id,NULL)) AS renew_7d_downgrade_sub_cnt
        ,COUNT(DISTINCT IF(is_resub_7d = 1,subscription_id,NULL)) AS resub_7d_sub_cnt
        ,COUNT(DISTINCT IF(is_renew_month = 1,subscription_id,NULL)) AS renew_month_sub_cnt
        ,COUNT(DISTINCT IF(is_renew_month = 1,user_id,NULL)) AS renew_month_user_cnt
        ,CAST(SUM(IF(is_renew_month = 1,COALESCE(next_charge_amount_usd,0),0)) AS DECIMAL(18,4)) AS renew_month_amount_usd
        ,COUNT(DISTINCT IF(is_expire_price_fallback = 1,subscription_id,NULL)) AS price_fallback_sub_cnt
        ,MAX(is_7d_closed) AS is_7d_closed
        ,COUNT(DISTINCT IF(is_renew_same_day = 1 AND renew_type = 'RENEW',subscription_id,NULL)) AS renew_same_day_auto_sub_cnt
        ,COUNT(DISTINCT IF(is_renew_same_day = 1 AND renew_type = 'RENEW',user_id,NULL)) AS renew_same_day_auto_user_cnt
        ,CAST(SUM(IF(is_renew_same_day = 1 AND renew_type = 'RENEW',COALESCE(next_charge_amount_usd,0),0)) AS DECIMAL(18,4)) AS renew_same_day_auto_amount_usd
        ,COUNT(DISTINCT IF(is_renew_7d = 1 AND renew_type = 'RENEW',user_id,NULL)) AS renew_7d_auto_user_cnt
        ,CAST(SUM(IF(is_renew_7d = 1 AND renew_type = 'RENEW',COALESCE(next_charge_amount_usd,0),0)) AS DECIMAL(18,4)) AS renew_7d_auto_amount_usd
        ,stat_ymd AS p_date
FROM    base
GROUP BY stat_ymd, platform_type, plan_cycle, plan_tier, renew_stage, borderline_tag
GROUPING SETS ((stat_ymd)
              ,(stat_ymd,platform_type)
              ,(stat_ymd,plan_cycle)
              ,(stat_ymd,plan_tier)
              ,(stat_ymd,renew_stage)
              ,(stat_ymd,borderline_tag)
              ,(stat_ymd,platform_type,plan_cycle)
              ,(stat_ymd,platform_type,plan_tier)
              ,(stat_ymd,platform_type,renew_stage)
              ,(stat_ymd,platform_type,borderline_tag)
              ,(stat_ymd,plan_cycle,plan_tier)
              ,(stat_ymd,plan_cycle,renew_stage)
              ,(stat_ymd,plan_cycle,borderline_tag)
              ,(stat_ymd,plan_tier,renew_stage)
              ,(stat_ymd,plan_tier,borderline_tag)
              ,(stat_ymd,renew_stage,borderline_tag)
              ,(stat_ymd,platform_type,plan_cycle,plan_tier)
              ,(stat_ymd,platform_type,plan_cycle,renew_stage)
              ,(stat_ymd,platform_type,plan_cycle,borderline_tag)
              ,(stat_ymd,platform_type,plan_tier,renew_stage)
              ,(stat_ymd,platform_type,plan_tier,borderline_tag)
              ,(stat_ymd,platform_type,renew_stage,borderline_tag)
              ,(stat_ymd,plan_cycle,plan_tier,renew_stage)
              ,(stat_ymd,plan_cycle,plan_tier,borderline_tag)
              ,(stat_ymd,plan_cycle,renew_stage,borderline_tag)
              ,(stat_ymd,plan_tier,renew_stage,borderline_tag)
              ,(stat_ymd,platform_type,plan_cycle,plan_tier,renew_stage)
              ,(stat_ymd,platform_type,plan_cycle,plan_tier,borderline_tag)
              ,(stat_ymd,platform_type,plan_cycle,renew_stage,borderline_tag)
              ,(stat_ymd,platform_type,plan_tier,renew_stage,borderline_tag)
              ,(stat_ymd,plan_cycle,plan_tier,renew_stage,borderline_tag)
              ,(stat_ymd,platform_type,plan_cycle,plan_tier,renew_stage,borderline_tag))
UNION ALL
SELECT  TO_DATE(stat_ymd,'yyyymmdd') AS stat_date
        ,CURRENT_TIMESTAMP() AS etl_time
        ,'APP' AS platform_type
        ,COALESCE(plan_cycle,'ALL') AS plan_cycle
        ,COALESCE(plan_tier,'ALL') AS plan_tier
        ,COALESCE(renew_stage,'ALL') AS renew_stage
        ,COALESCE(borderline_tag,'ALL') AS borderline_tag
        ,COUNT(DISTINCT subscription_id) AS expire_sub_cnt
        ,COUNT(DISTINCT user_id) AS expire_user_cnt
        ,CAST(SUM(COALESCE(expire_amount_usd,0)) AS DECIMAL(18,4)) AS expire_amount_usd
        ,COUNT(DISTINCT IF(is_renew_same_day = 1,subscription_id,NULL)) AS renew_same_day_sub_cnt
        ,COUNT(DISTINCT IF(is_renew_same_day = 1,user_id,NULL)) AS renew_same_day_user_cnt
        ,CAST(SUM(IF(is_renew_same_day = 1,COALESCE(next_charge_amount_usd,0),0)) AS DECIMAL(18,4)) AS renew_same_day_amount_usd
        ,COUNT(DISTINCT IF(is_renew_7d = 1,subscription_id,NULL)) AS renew_7d_sub_cnt
        ,COUNT(DISTINCT IF(is_renew_7d = 1,user_id,NULL)) AS renew_7d_user_cnt
        ,CAST(SUM(IF(is_renew_7d = 1,COALESCE(next_charge_amount_usd,0),0)) AS DECIMAL(18,4)) AS renew_7d_amount_usd
        ,COUNT(DISTINCT IF(is_renew_7d = 1 AND renew_type = 'RENEW',subscription_id,NULL)) AS renew_7d_auto_sub_cnt
        ,COUNT(DISTINCT IF(is_renew_7d = 1 AND renew_type = 'UPGRADE',subscription_id,NULL)) AS renew_7d_upgrade_sub_cnt
        ,COUNT(DISTINCT IF(is_renew_7d = 1 AND renew_type = 'CYCLE_RESET',subscription_id,NULL)) AS renew_7d_reset_sub_cnt
        ,COUNT(DISTINCT IF(is_renew_7d = 1 AND renew_type = 'DOWNGRADE',subscription_id,NULL)) AS renew_7d_downgrade_sub_cnt
        ,COUNT(DISTINCT IF(is_resub_7d = 1,subscription_id,NULL)) AS resub_7d_sub_cnt
        ,COUNT(DISTINCT IF(is_renew_month = 1,subscription_id,NULL)) AS renew_month_sub_cnt
        ,COUNT(DISTINCT IF(is_renew_month = 1,user_id,NULL)) AS renew_month_user_cnt
        ,CAST(SUM(IF(is_renew_month = 1,COALESCE(next_charge_amount_usd,0),0)) AS DECIMAL(18,4)) AS renew_month_amount_usd
        ,COUNT(DISTINCT IF(is_expire_price_fallback = 1,subscription_id,NULL)) AS price_fallback_sub_cnt
        ,MAX(is_7d_closed) AS is_7d_closed
        ,COUNT(DISTINCT IF(is_renew_same_day = 1 AND renew_type = 'RENEW',subscription_id,NULL)) AS renew_same_day_auto_sub_cnt
        ,COUNT(DISTINCT IF(is_renew_same_day = 1 AND renew_type = 'RENEW',user_id,NULL)) AS renew_same_day_auto_user_cnt
        ,CAST(SUM(IF(is_renew_same_day = 1 AND renew_type = 'RENEW',COALESCE(next_charge_amount_usd,0),0)) AS DECIMAL(18,4)) AS renew_same_day_auto_amount_usd
        ,COUNT(DISTINCT IF(is_renew_7d = 1 AND renew_type = 'RENEW',user_id,NULL)) AS renew_7d_auto_user_cnt
        ,CAST(SUM(IF(is_renew_7d = 1 AND renew_type = 'RENEW',COALESCE(next_charge_amount_usd,0),0)) AS DECIMAL(18,4)) AS renew_7d_auto_amount_usd
        ,stat_ymd AS p_date
FROM    base
WHERE   platform_type IN ('IOS','ANDROID')
GROUP BY stat_ymd, plan_cycle, plan_tier, renew_stage, borderline_tag
GROUPING SETS ((stat_ymd)
              ,(stat_ymd,plan_cycle)
              ,(stat_ymd,plan_tier)
              ,(stat_ymd,renew_stage)
              ,(stat_ymd,borderline_tag)
              ,(stat_ymd,plan_cycle,plan_tier)
              ,(stat_ymd,plan_cycle,renew_stage)
              ,(stat_ymd,plan_cycle,borderline_tag)
              ,(stat_ymd,plan_tier,renew_stage)
              ,(stat_ymd,plan_tier,borderline_tag)
              ,(stat_ymd,renew_stage,borderline_tag)
              ,(stat_ymd,plan_cycle,plan_tier,renew_stage)
              ,(stat_ymd,plan_cycle,plan_tier,borderline_tag)
              ,(stat_ymd,plan_cycle,renew_stage,borderline_tag)
              ,(stat_ymd,plan_tier,renew_stage,borderline_tag)
              ,(stat_ymd,plan_cycle,plan_tier,renew_stage,borderline_tag))
)
,en AS
(   -- 码表展示名（ADS 应用层转码）
    SELECT  enum_type, code, name_zh
    FROM    dim_pollo_common_enum_nfn
    WHERE   enum_type IN ('PLATFORM','PLATFORM_GROUP','PLAN_CYCLE','PLAN_TIER','RENEW_STAGE','BORDERLINE_TAG')
)
SELECT  /*+ MAPJOIN(e1, e2, e3, e4, e5, e6) */
        a.stat_date, a.etl_time, a.platform_type, a.plan_cycle, a.plan_tier, a.renew_stage, a.borderline_tag
        ,a.expire_sub_cnt, a.expire_user_cnt, a.expire_amount_usd
        ,a.renew_same_day_sub_cnt, a.renew_same_day_user_cnt, a.renew_same_day_amount_usd
        ,a.renew_7d_sub_cnt, a.renew_7d_user_cnt, a.renew_7d_amount_usd
        ,a.renew_7d_auto_sub_cnt, a.renew_7d_upgrade_sub_cnt, a.renew_7d_reset_sub_cnt, a.renew_7d_downgrade_sub_cnt
        ,a.resub_7d_sub_cnt, a.renew_month_sub_cnt, a.renew_month_user_cnt, a.renew_month_amount_usd
        ,a.price_fallback_sub_cnt, a.is_7d_closed
        ,COALESCE(e1.name_zh, e2.name_zh) AS platform_type_name   -- APP 只在端组里
        ,e3.name_zh AS plan_cycle_name
        ,e4.name_zh AS plan_tier_name
        ,e5.name_zh AS renew_stage_name
        ,e6.name_zh AS borderline_tag_name
        ,a.renew_same_day_auto_sub_cnt, a.renew_same_day_auto_user_cnt, a.renew_same_day_auto_amount_usd
        ,a.renew_7d_auto_user_cnt, a.renew_7d_auto_amount_usd
        ,a.p_date
FROM    agg a
LEFT JOIN en e1 ON e1.enum_type = 'PLATFORM'       AND a.platform_type  = e1.code
LEFT JOIN en e2 ON e2.enum_type = 'PLATFORM_GROUP' AND a.platform_type  = e2.code
LEFT JOIN en e3 ON e3.enum_type = 'PLAN_CYCLE'     AND a.plan_cycle     = e3.code
LEFT JOIN en e4 ON e4.enum_type = 'PLAN_TIER'      AND a.plan_tier      = e4.code
LEFT JOIN en e5 ON e5.enum_type = 'RENEW_STAGE'    AND a.renew_stage    = e5.code
LEFT JOIN en e6 ON e6.enum_type = 'BORDERLINE_TAG' AND a.borderline_tag = e6.code
;
