-- 由 Sq_ 文件头 DDL 生成, 两处保持一致
CREATE TABLE IF NOT EXISTS dwd_pollo_transaction_subscription_period_dip (
  subscription_id               STRING          COMMENT '订阅ID',
  etl_time                      TIMESTAMP       COMMENT 'ETL写入时间',
  period_end_date               DATE            COMMENT '周期结束日(到期日)',
  user_id                       STRING          COMMENT '用户ID',
  period_seq                    BIGINT          COMMENT '该订阅的第几个周期(按结束日排序, 从 1 起)',
  period_start_time             DATETIME        COMMENT '周期开始时间(current_period_start)',
  period_event_date             DATE            COMMENT '周期首次出现日(首个版本 start_date, 即扣款 / 续上的日子)',
  is_trial_period               INT             COMMENT '1-是|0-否；周期内出现过 trialing',
  last_status                   STRING          COMMENT '周期内最后一个版本的状态',
  is_cancel_at_period_end       INT             COMMENT '1-是|0-否；周期内最后一个版本设置了到期取消',
  charge_transaction_id         STRING          COMMENT '本周期扣款交易ID(首个版本 latest_transaction_id)',
  charge_payment_id             STRING          COMMENT '本周期扣款支付记录ID',
  charge_pay_type               STRING          COMMENT '本周期扣款支付类型(NEW_SUB/RESUBSCRIBE/RENEW/UPGRADE/CYCLE_RESET/DOWNGRADE…)',
  charge_amount_usd             DECIMAL(38,18)  COMMENT '本周期扣款实收美元(规范: 缺汇率为NULL)',
  price_id                      STRING          COMMENT '扣款对应商品价格ID',
  platform_type                 STRING          COMMENT '扣款支付端: WEB|IOS|ANDROID|UNKNOWN(关联不到订单; 10-30 由 NULL 改); 11-04 起关联不到时取同订阅相邻周期',
  plan_tier                     STRING          COMMENT '规范档位(商品维); 11-04 起关联不到时取同订阅相邻周期',
  plan_cycle                    STRING          COMMENT '周期(商品维); 11-04 起关联不到时取同订阅相邻周期',
  is_period_ended               INT             COMMENT '1-是|0-否；周期结束日 <= 业务日',
  has_next_period               INT             COMMENT '1-是|0-否；有下一个已付费周期(续上了); 11-05 起只认有效实付',
  next_period_event_date        DATE            COMMENT '下一个已付费周期的第一笔有效实付日(续上日); 11-05 前为拉链下一周期出现日',
  renew_lag_days                BIGINT          COMMENT '续上间隔天数 = 下一周期出现日 - 本周期结束日(可为负: 提前续)',
  next_charge_amount_usd        DECIMAL(38,18)  COMMENT '下一周期扣款实收美元(续订金额)',
  next_charge_pay_type          STRING          COMMENT '下一周期扣款支付类型(RENEW/UPGRADE/CYCLE_RESET/DOWNGRADE…); 没有下一周期或关联不到订单为NULL; 11-04 新增',
  is_expire_cohort              INT             COMMENT '1-是|0-否；计入到期(DA 4.3 分母): 非试用、已付费(11-05 加)周期, 且没有下一周期或下一周期出现日 >= 结束日 - 1 天(提前更多 = 中途被接替); 11-04 新增',
  renew_stage                   STRING          COMMENT '续订阶段: FIRST 首续(本周期及以前扣款都不是 RENEW)|REPEAT 复续; 11-04 新增',
  expire_amount_usd             DECIMAL(38,18)  COMMENT '应续金额美元: 变更单用 SKU 标价 × 汇率, 标价或汇率为空用同订阅上一周期实收兜底; 其余为本周期扣款实收, 关联不到订单用同订阅相邻周期实收; 整个订阅都关联不上为NULL; 11-04 新增',
  is_expire_price_fallback      INT             COMMENT '1-是|0-否；应续金额用了兜底(变更单缺标价, 或本周期扣款关联不到订单); 11-04 新增',
  user_next_new_sub_date        DATE            COMMENT '同用户本周期首次出现日及以后第一笔有效实付新开订阅(NEW_SUB/RESUBSCRIBE, 不含本周期扣款)的支付日; 没有为NULL; 11-04 新增',
  is_paid_period                INT             COMMENT '1-是|0-否；本周期有有效实付(有效订单、金额 > 0 的订阅类付款归到本周期); 0 = 拉链推进了周期但没付成功(Stripe 发票未付后取消 / 欠费)或试用; 11-05 新增',
  is_order_derived              INT             COMMENT '1-是|0-否；周期由订单推算(拉链里没有这期, 多为 2026-05 拉链开始前的老订阅): 结束日 = 订单有效期止 + 1; 11-05 新增',
  first_paid_date               DATE            COMMENT '本周期第一笔有效实付的付款日; 没有为NULL; 11-05 新增'
)
COMMENT '交易域订阅计费周期事实: 一行=订阅x计费周期; 是否续上、隔几天续上、扣款与续订金额'
PARTITIONED BY (p_date STRING COMMENT '周期结束日 yyyymmdd')
LIFECYCLE 3650;
