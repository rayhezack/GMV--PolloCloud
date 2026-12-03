--MaxCompute SQL
--********************************************************************--
-- 订单明细视图（一行 = 一条付款记录 = 订单事实 + 订单累计快照的退款 / 订阅字段）
-- 对象: dwd_pollo_transaction_order_detail_view（VIEW, 不存数据; 开发环境建在 mc_dev, 生产建在 mc_prd）
-- 命名（10-21 Felix 定）: 视图统一用后缀 _view（层级前缀不变, 与同层表排在一起）; 视图没有分区, p_date 是普通列, 日期条件下推到底表。
-- 用途（10-21 DA 提）: 查金额要同时看订单事实和快照两张表不方便, 本视图把两张表按 payment_id + p_date 拼好, DA 只查这一张。
--   不新建物理宽表（方案 A, Felix 10-21 定: DA 在 MaxCompute 查数）; 口径规则仍只在两张 DWD 实现, 视图不加任何逻辑;
--   唯一的关联是支付类型字典: pay_type_da（DA 叫法）10-22 起不存订单事实, 由本视图按 pay_type 查字典 pay_type_name_da。
-- 查询: 必须带 p_date 范围（如 WHERE p_date BETWEEN '20261014' AND '20261020'）, 分区条件会下推到两张底表。
-- 维护: 视图列是写死的; 两张底表加列 / 改列名后, 要用本文件重建视图（CREATE OR REPLACE VIEW）, 并在数据地图核对列数。
-- 依赖: dwd_pollo_transaction_order_dip、dwd_pollo_transaction_order_snapshot_dip、dim_pollo_transaction_pay_type_nfn、
--   dws_pollo_transaction_order_pay_attempt_dip（11-02, 成单前失败次数与最后失败原因）（同项目）; 无调度节点。
--********************************************************************--
CREATE OR REPLACE VIEW dwd_pollo_transaction_order_detail_view
(
    payment_id                   COMMENT '支付记录ID(业务库 PaymentRecordsSub.id, 主键)',
    transaction_id               COMMENT '支付交易ID(渠道交易号, 与 payment_id 一一对应, 数据质量 TXN_DUP 每日校验; 退款按此关联; 同一订阅每次扣款各有交易号)',
    user_id                      COMMENT '用户ID(User.id; 去空格, 空为NULL)',
    customer                     COMMENT '支付渠道客户ID: Stripe 为 cus_…, Apple 多为原始交易号(同一订阅不变), Google 为 GPA_…, PayInsider 为 CI…; 空为NULL',
    prebook_id                   COMMENT '下单预约ID(网页支付链路关联用; 2026-07-16 起有值, 空为NULL)',
    pay_time                     COMMENT '支付时间(date_created, 北京时间)',
    status_raw                   COMMENT '支付状态原值(paid/succeeded/complete/空等, 未清洗; 现行口径均不过滤, 统计勿用)',
    description_raw              COMMENT '交易描述原值(subscription_create/cycle/update、free trial、addon、pollo credits、api credits); 统计用 pay_type / product_type',
    product_type                 COMMENT '产品类型: SUBSCRIPTION 订阅(含 free trial)|ADDON 加量包(含 pollo credits)|API API积分|OTHER 其他',
    sub_event                    COMMENT '订阅事件: NEW 新订|RENEW 续订|UPGRADE 升级|NA 非订阅或免费试用',
    gateway                      COMMENT '支付渠道: apple|google|stripe|payinsider|paypal(业务 platform_name 转小写)',
    channel_price_id_raw         COMMENT '渠道价格ID原值(业务 prices_id = 关系表 platform_price_id; 周期重置单可能是两个ID逗号拼接); 商品关联用 price_id',
    price_id                     COMMENT '商品价格ID(经关系表映射; 映射不到为NULL)',
    pay_platform                 COMMENT '付费端(买的是哪端的商品): iOS|Android|Web|未知; 规则见文件头(与 DA 三层判定逐行一致)',
    order_platform               COMMENT '下单端(在哪下的单): PC|H5|App|API|未知; 业务 order_platform 2026-08-11 起才记录, 之前及未记录的网页单为未知; App 单恒为 App',
    payment_country              COMMENT '支付国家原值(去空格, 空为NULL; 2026-03-25 起有值; 未做 ISO 校验)',
    currency                     COMMENT '币种(大写)',
    amount_original              COMMENT '订单金额(原币金额 × 100 的整数, 日元等无分币种也 × 100; 业务 amount); 原币元 = /100',
    amount_received_original     COMMENT '实收金额(原币 × 100; 业务 amount_received); 截至 10-21 与订单金额全量相等, 不扣退款(退款见订单累计快照)',
    fx_rate_date                 COMMENT '汇率取数日 yyyymmdd(支付日, 早于20260522取20260522)',
    fx_rate                      COMMENT '原币兑美元汇率(USD为1); 缺失为NULL',
    is_fx_missing                COMMENT '1-是|0-否；是否缺汇率(缺则规范美元金额为NULL)',
    is_fx_floor_date             COMMENT '1-是|0-否；支付日早于20260522、按20260522汇率回退(订单收入 ADS fx_fallback 统计用)',
    amount_usd                   COMMENT '订单金额美元=amount/100×汇率; 缺汇率NULL; 未取整',
    amount_received_usd          COMMENT 'GMV 口径: 实收金额美元=amount_received/100×汇率(10-21 文皓定); 缺汇率NULL; 未取整; 不扣退款, 净额见订单累计快照 revenue_usd_amount',
    amount_received_usd_legacy   COMMENT '旧口径实收美元: 缺汇率按1(支付日汇总 DWS、续费 DWS 现行); 对账用, 切换后删除',
    is_risk_order                COMMENT '1-是|0-否；风控单(filter_reason 非空)',
    is_free_trial                COMMENT '1-是|0-否；免费试用记录(description=free trial)',
    pay_type                     COMMENT '支付类型(字典 dim_pollo_transaction_pay_type_nfn): NEW_SUB 首订|RESUBSCRIBE 重新订阅|UPGRADE 套餐升级|CYCLE_RESET 周期重置|DOWNGRADE 套餐降级|ADDON|RENEW|API|TRIAL|OTHER; 10-20 新增, 10-22 拆套餐变更',
    is_first_paid                COMMENT '1-是|0-否；用户历史首笔实付(订单金额>0、非免费试用, 不论风控, 按支付时间与记录ID); 10-20 新增',
    pay_date                     COMMENT '付款日(同分区); 10-21 新增',
    pay_type_da                  COMMENT '付费类型(DA, 字典 pay_type_name_da): 新单|套餐升级|周期重置|套餐降级|积分包|续费|API积分|其他; 10-21 新增, 10-22 拆套餐升级 / 周期重置 / 降级',
    product_name                 COMMENT 'SKU 名(商品维); 10-21 新增',
    usage_count                  COMMENT 'SKU 每期积分额度(商品维); 10-21 新增',
    duration                     COMMENT '订阅时长(月, 商品维); 12=年付, 1=月付或周付; 10-21 新增',
    is_addon_sku                 COMMENT '1-是|0-否；积分包 SKU(商品维 is_add); 10-21 新增',
    sub_period_da                COMMENT '订阅周期(DA): API|积分包|周订|年订|月订|其他; 10-21 新增',
    plan_tier_da                 COMMENT '档位(DA): API|积分包|Trial|Weekly|Yearly|Free|Ultra|Max|Premium|Pro|Plus|Lite|未知; 10-21 新增',
    sku_combo_da                 COMMENT 'SKU 组合(DA): 档位_周期_积分, 如 Ultra_月订_5000; 10-21 新增',
    is_unlimit                   COMMENT '1-是|0-否；Unlimit 档: 订阅单且 SKU 含 ultra 或 usage_count >= 5000; 10-21 新增',
    sub_period_end_date          COMMENT '本期订阅有效期止: 周订+7天 / 年订+12月 / 其余+1月, 再减1天; 非订阅单NULL; 10-21 新增',
    is_ios_third_party           COMMENT '1-是|0-否；iOS 三方支付: 付费端 iOS 但渠道不是 apple(App 商品走网页支付); 10-21 新增',
    email                        COMMENT '用户邮箱(用户镜像, 小写); 账号维查不到的用户为NULL; 10-21 新增',
    reg_country                  COMMENT '注册国家原值(账号维); 空记「未知」; 10-21 新增',
    reg_platform                 COMMENT '注册端: iOS|Android|Web|未知(账号维); 10-21 新增',
    is_reg_pay_platform_diff     COMMENT '1-是|0-否；注册端组(Web/App) ≠ 付费端组(pay_platform); 注册端未知为0; 10-21 新增',
    is_internal_account          COMMENT '1-是|0-否；内部账号(仓库规则: 账号维 account_type IN (2,12)); 10-21 新增',
    is_internal_user             COMMENT '1-是|0-否；内部 / 测试账号(DA 规则: 4 个固定 UID 或内部邮箱后缀); 10-21 新增',
    is_paid_amount               COMMENT '1-是|0-否；订单金额 > 0(0 元单保留, 只打标); 10-21 新增',
    is_valid_order               COMMENT '1-是|0-否；有效订单: 非风控且两种内部规则都未命中; 10-21 新增',
    paid_time                    COMMENT '付款成功时间(业务 paid_at, 北京时间); 2026-09 底起有值, 之前为NULL; 归日仍按 pay_time(date_created, 业务改版后为发票创建时间); 10-21 新增',
    acquirer                     COMMENT '收单方原值(去空格): Payinsider 下 Checkout.com|Adyen|Ebanx|Payssion|BharatPay|Airwallex|PayU 等, 新收单方原样保留; 其余渠道及早期未记录为NULL; 10-21 新增',
    update_judge_basis           COMMENT '套餐变更判定依据(仅订单金额 > 0 的 subscription_update, 及按重置记录改判的 Payinsider 周期扣款, 其余NULL): 订单币种标价|标准标价|积分|无法判断|重置记录; 10-22 新增, 11-24 加重置记录',
    sku_list_price_original      COMMENT '本单 SKU 标价(订单币种, 原币 × 100; 商品维当天标价; App 商店非 USD 单、映射不到商品为NULL); 变更单实收为补差价, 全价看本列; 10-22 新增',
    subscribe_id                 COMMENT '订阅ID: 交易号精确命中优先, 订阅类付款再按 customer / 用户 + 周期兜底(见文件头); 匹配不上为NULL',
    is_refunded                  COMMENT '1-是|0-否；有退款',
    refund_orig_amount           COMMENT '退款原始货币值 = Σ退款发生额 / 100',
    refund_usd_amount            COMMENT '退款美元值 = 退款原始货币值 × 本单付款日汇率',
    is_full_refund               COMMENT '1-是|0-否；全额退款(退款 >= 实收金额)',
    revenue_usd_amount           COMMENT '净额美元 = 实收美元金额(amount_received_usd) - 退款美元值; 全额退款为0',
    last_refund_date             COMMENT '最近一次退款完成日; 无退款为NULL',
    subscribe_match_method       COMMENT 'subscribe_id 的匹配方式: TXN 交易号精确|CUSTOMER 客户ID+周期|USER 用户+周期(Google); 无订阅为NULL; 10-21 新增',
    pre_pay_fail_cnt             COMMENT '成单前失败次数(同渠道同支付号或同下单号, 付款前 30 天内; 订单支付尝试汇总); 11-02 新增',
    last_pay_fail_time           COMMENT '成单前最后一次失败时间; 没有为NULL; 11-02 新增',
    last_pay_fail_category       COMMENT '成单前最后一次失败的原因归类(码表 PAYMENT_FAILURE_CATEGORY); 没有为NULL; 11-02 新增',
    last_pay_fail_code_raw       COMMENT '成单前最后一次失败的原因码原值; 没有为NULL; 11-02 新增',
    sub_order_type               COMMENT '订阅订单类型(DA 4.2 一级): FIRST_SUB 首订|RENEWAL 续订|RESUBSCRIBE 断约重新订阅|OTHER 其他; 非订阅单、0 元单为NULL; 判定见订单事实; 11-04 新增',
    sub_order_type_detail        COMMENT '订阅订单类型(DA 4.2 二级): 续订拆 RENEWAL_AUTO 自动扣费|RENEWAL_UPGRADE 升级|RENEWAL_CYCLE_RESET 重置周期|RENEWAL_DOWNGRADE 降级, 其余同一级; 11-04 新增',
    p_date                       COMMENT '支付日 yyyymmdd(同订单事实分区); 查询务必带 p_date 范围'
)
COMMENT '订单明细视图: 订单事实 + 订单累计快照(退款、净额、订阅ID); 一行=一条付款记录; 查询必须带 p_date 范围'
AS
SELECT  o.payment_id
        ,o.transaction_id
        ,o.user_id
        ,o.customer
        ,o.prebook_id
        ,o.pay_time
        ,o.status_raw
        ,o.description_raw
        ,o.product_type
        ,o.sub_event
        ,o.gateway
        ,o.channel_price_id_raw
        ,o.price_id
        ,o.pay_platform
        ,o.order_platform
        ,o.payment_country
        ,o.currency
        ,o.amount_original
        ,o.amount_received_original
        ,o.fx_rate_date
        ,o.fx_rate
        ,o.is_fx_missing
        ,o.is_fx_floor_date
        ,o.amount_usd
        ,o.amount_received_usd
        ,o.amount_received_usd_legacy
        ,o.is_risk_order
        ,o.is_free_trial
        ,o.pay_type
        ,o.is_first_paid
        ,o.pay_date
        ,t.pay_type_name_da AS pay_type_da
        ,o.product_name
        ,o.usage_count
        ,o.duration
        ,o.is_addon_sku
        ,o.sub_period_da
        ,o.plan_tier_da
        ,o.sku_combo_da
        ,o.is_unlimit
        ,o.sub_period_end_date
        ,o.is_ios_third_party
        ,o.email
        ,o.reg_country
        ,o.reg_platform
        ,o.is_reg_pay_platform_diff
        ,o.is_internal_account
        ,o.is_internal_user
        ,o.is_paid_amount
        ,o.is_valid_order
        ,o.paid_time
        ,o.acquirer
        ,o.update_judge_basis
        ,o.sku_list_price_original
        ,s.subscribe_id
        ,s.is_refunded
        ,s.refund_orig_amount
        ,s.refund_usd_amount
        ,s.is_full_refund
        ,s.revenue_usd_amount
        ,s.last_refund_date
        ,s.subscribe_match_method
        ,pa.pre_pay_fail_cnt
        ,pa.last_fail_time AS last_pay_fail_time
        ,pa.last_fail_category AS last_pay_fail_category
        ,pa.last_fail_code_raw AS last_pay_fail_code_raw
        ,o.sub_order_type
        ,o.sub_order_type_detail
        ,o.p_date
FROM    dwd_pollo_transaction_order_dip o
LEFT JOIN dwd_pollo_transaction_order_snapshot_dip s
ON      o.payment_id = s.payment_id
AND     o.p_date = s.p_date
LEFT JOIN dim_pollo_transaction_pay_type_nfn t
ON      o.pay_type = t.pay_type
LEFT JOIN dws_pollo_transaction_order_pay_attempt_dip pa
ON      o.payment_id = pa.payment_id
AND     o.p_date = pa.p_date
;
