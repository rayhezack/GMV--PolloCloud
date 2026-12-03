# Pollo 归因看板：图表数据血缘与口径

以下是当前代码的读取链路；MaxCompute 上游表由同步 SQL 读取，D1 表由 Worker API 聚合。`all`、`web`、`app` 是端口筛选，不能把 `all` 与子端口再次相加。业务周为周六至周五，周日均使用实际可比日期数。

血缘入口：`client/public/data-lineage.html`，四个主题的交互图位于 `client/public/lineage/`；可在「数据与口径 → 图表血缘」直接切换，也可全屏探索。展示代码中实际表名、落库表和消费接口；搜索、节点聚焦、关系追踪与源码定位由 Archify 3.2 提供。图的箭头统一表示数据从上游流向消费者；细节参见节点与下表。图按当前 SQL 消费依赖绘制，不声称已经验证数仓 ADS 自身未提供的更上游建模链路。投放主题规格与更新凭据见 `client/public/lineage/operations.spec.json` 和 `operations.delivery.json`；本次按 2026-12-02 确认的投放日数据源更新。

| 页面 / 图表 | MaxCompute 上游 | D1 落表与读取接口 | 口径边界 |
| --- | --- | --- | --- |
| GMV 趋势三指标卡、迷你趋势、收入趋势支付结果线 | `ads_pollo_transaction_gmv_attribution_daily_dip` | `pollo_da_fact_rows`（`pay_type`，`NONE`、非汇总支付结果）→ `/api/dashboard/overview` 的 `payTypeTrend` | 大盘含主动付费、自动续订、API；主动付费只取 `ACTIVE_PAYMENT`，API 单列。卡片展示所选范围内最新日期单日值，WoW 对比 7 天前同日；折线保留所选范围全部可用日期。不得用漏斗 GMV 替代。 |
| GMV 趋势漏斗指标、支付链路趋势和驱动 | `ads_pollo_transaction_paywall_user_daily_dip` | `pollo_da_chain_funnel`、`pollo_da_chain_breakdown` → `/api/dashboard/overview`、`/api/dashboard/attributions?dimension=chain`、`/api/dashboard/chain-funnel` | 用户-日链路归因；未串联支付不被分配到过程指标。 |
| 付费类型贡献、套餐与功能/模型下钻 | `ads_pollo_transaction_gmv_attribution_daily_dip` | `pollo_da_fact_rows`（`pay_type`）→ `/api/dashboard/attributions?dimension=pay_type`、`/api/dashboard/payment-trend` | 结果为 `NONE`；下钻仅取所选的 `CREATION_MODE`、`MODEL` 或 `ACTUAL_MODEL`。不同归因模式不能相加；成本汇总行不计入 GMV。 |
| 付费下钻国家层级 / 注册新老 / 注册端 | `dwd_pollo_transaction_order_dip` 联合 `dim_pollo_user_account_dfp` 最新快照 | `pollo_da_payment_registration` → 付费下钻读取及核对 | 国家层级按订单 `reg_country` 关联 `dim_pollo_common_country_tier_nfn` 的 `country_tier`（T1/T2/T3，清单外及未知归 T2），在入库前聚合且不存储国家明细；注册端取订单 `reg_platform`，页面端筛选仍取 `pay_platform`；新老按注册日期和当前业务周判定，无法匹配为“未知”。独立订单口径需与结果总额对账，失败时不展示拆分。归因 SQL 本身没有这些字段。 |
| 自动续订到期 cohort 及驱动 | `ads_pollo_transaction_renewal_cohort_daily_dip` | `pollo_da_renewal_cohort_daily` → `pollo_da_renewal_daily_read` → 链路、趋势、概览及报告取证 | 到期日归组；金额/人数统一取 `renew_7d_auto_amount_usd` / `renew_7d_auto_user_cnt`。整体和端人数取对应 ALL 去重汇总，套餐拆解取档位×周期 ALL；人数不可跨套餐相加。保存应续金额、7d总续费金额与金额续费率（总续费、自动扣费分别保存，零分母为NULL）。2026-05-26 起有数据，更早未覆盖；08:00 启动后回刷近40个到期日。 |
| 创作指标卡、创作趋势、功能表现（日 / 周） | `ads_pollo_creation_function_chain_daily_dip` | `pollo_da_creation_overall_daily`、`pollo_da_creation_function_daily` → `/api/dashboard/creative-overview` | 源表 `creation_mode=user_type=pay_gmv_usd_30d='汇总'` 为整体，非汇总为功能明细；功能用户跨功能不可简单求和。此 Tab 不展示源表 `gmv_usd`。 |
| 创作分层、创作渗透率与人均创作任务 | `ods_pollo_log_event_dip`、`dwd_video_pollo_video_generate_record_dfp` | `pollo_da_fact_rows`（`creative`）→ `/api/dashboard/attributions?dimension=creative`；整体活跃 UV 也接入 `creative-overview` | 活跃人群与近 30 日创作次数分层；渗透率的分子、分母必须同一活跃人群。 |
| 投放指标卡、国家周对比、渠道分析 | `ads_pollo_ad_attribution_delivery_daily_hip` | `pollo_da_ads_delivery_daily` → `/api/dashboard/ads-overview` | 展示点击、成本、展示、注册与回收；国家表按所选指标分析周的绝对日均值降序，不按变化量排序。 |
| 投放日 Cohort LTV / ROAS / CAC | `ads_pollo_ad_attribution_delivery_daily_hip` | `pollo_da_ads_delivery_daily` → `/api/dashboard/ads-overview` 的 `cohortMatrix` | Web 按首次访问日（无法回连时用注册日）、App 按首次安装日归组；注册数取 `reg_user_cnt_d0`，`LTV=投放日起累计 GMV/D0注册人数`，`CAC=投放日广告成本/D0注册人数`；未成熟或缺失的回收窗口为空，不补零。 |
| GMV 异动提醒与产品动作查询 | 支付结果、链路源表；飞书 Base 产品动作 | `pollo_da_fact_rows_read` 的总 GMV → 异动接口；链路/续订日期用于共同覆盖检查；`pollo_da_product_actions`、`pollo_da_product_action_details` → `/api/dashboard/product-actions` | 大盘、Web、App 各自以最近 12 个完整业务周的每日 GMV 计算历史变化率；较前一日、上周同日各自使用 max(P95, 10%) / min(P5, -10%)，任一触发即异动。10% 是最低门槛，不是固定阈值。日历、折线红圈和右侧线索只显示所选端的真实触发，汇总陪同诊断不是额外的触发信号。产品动作不计入 GMV，也不代表因果归因。 |

## 创作 GMV 差异的核查

之前创作功能表把创作链路源表的 `gmv_usd` 标成“归因GMV”，而大盘 GMV 来自支付结果 `NONE` 行。二者聚合维度和端口归属并非同一接口，不能因为名字相同就作为相同指标比较。本地 D1 的 **2026-11-04** 数据：创作链路 `platform_type='汇总'` 为 **$143,716.65**，支付结果 `platform='all'` 同为 **$143,716.65**；但创作 `WEB` 为 **$115,240.65**，支付结果 `web` 为 **$106,753.20**，相差 **$8,487.45**。这证明不能用全端某日相等来保证各端、各周的对账，更不能据此推断截图中 11 月 7 日的差额成因。创作 Tab 因此移除此字段，保留任务、用户、成功、采纳、留存等创作指标。需要精确解释特定日期差异时，应同时取源表分端行和支付结果行按日期核对。

关键实现：`server/modules/maxcompute/{middle-table-sql,chain-funnel-sql,creation-chain-sql,ads-sql,payment-registration-sql,sql-templates}.ts`、`worker/index.ts`、`client/src/pages/DashboardPage/DashboardPage.tsx`。

## 付费类型业务分层

当前功能/模型归因直接读取 ADS 的 `allocated_gmv_usd` 与 `attribution_name`，不在看板侧按用户—自然日、`source_function` 或 `form_type` 重新归因。`NONE`、`CREATION_MODE`、`MODEL`、`ACTUAL_MODEL` 是独立视角，收入按所选全部/主动付费/自动续订/API 范围筛选。业务周使用相同业务日的日均变化；贡献度分母为当前所选范围的日均净变化。模型成本取 MODEL / ACTUAL_MODEL 全量创作成本的双汇总行，不能按收入类别缩放，不能重复计入 GMV。2026 年 1—9 月旧数据仅支持大盘和创作模式，不能将其事件匹配说明套用于当前 ADS。

`pollo_da_payment_registration` 保留订单的注册端 `reg_platform`、SKU 组合 `sku_combo_da`（存为 `sku`）、档位 `plan_tier_da`、周期 `sub_period_da`、积分额度 `usage_count`，以及变更前对应字段。SKU 使用仓库的“档位_周期_积分”组合，避免把笼统的商品标题 Pro 误作唯一 SKU；显示时格式化为“Pro · 800 积分 · 月付”。

升级/重置前值通过 `dwd_pollo_transaction_order_snapshot_dip` 的付款记录—订阅关联，按同用户、同订阅、同支付端内的支付时间找上一笔有效实付订阅单。订阅映射包含上游 TXN / CUSTOMER / USER 匹配；聚合映射确保每笔订单只保留唯一订阅。读取 2024-10-14（订单最早分区）至窗口结束日的历史后再截取支付窗口，避免窗口首日丢失前值。订阅不唯一、无更早付款、同时间无法确定前后、SKU 缺失均保留未知，不用跨订阅或跨端订单补值。

自动续订默认按 SKU、套餐升级按前后 SKU 组合、积分包按积分额度、重置订阅周期按前后周期组合；通用注册维度继续可选。筛选只改变表格；点击分层后按同一标签口径读取近一个月趋势，复用原日趋势组件。未知分组参与金额守恒，未通过按日付费类型核对的数据不展示。

续订源于 2026-12-03 切换：旧 `pollo_da_fact_rows/renewal` 保留回滚，不参与新口径查询。支付结果自动续订收入仍按支付日读取订单归因 ADS，不能用 cohort 收入覆盖。比率跨日期/端聚合时必须重新用金额分子之和除以应续金额之和，不能平均日率或把 ALL 与子切片一起求和。
