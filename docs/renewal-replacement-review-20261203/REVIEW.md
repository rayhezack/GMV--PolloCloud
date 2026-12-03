# 自动续订源替换评估与 11/30 对账

**结论：可以用新表替换当前看板的续订 cohort 数据源。11/30 全端新表 7d 自动扣费金额与订单视图相差 -1.98%，旧表相差 -14.28%；Web、App 均为新表更接近。替换必须同时调整汇总切片读取、新增应续金额存储及历史回刷。**

本轮只读核验、保存评估与 SQL 草案，未修改运行时代码、未写入远程 D1、未部署。按用户要求直接比较 11/30 数值，不按 7 天是否成熟排除日期。读取时间为 2026-12-03；新表 ETL 时间为当日 03:36:58.836，11/30 的 `is_7d_closed=0`，本报告不将其当作阻塞条件。

## 金额比较

单位 USD；差额 = 对比表金额 - 订单视图金额，差异率 = 差额 / 订单视图金额。

| 范围 | 订单视图自动续费 | 旧表当日续订 | 旧表差额 / 差异率 | 新表 7d 自动扣费 | 新表差额 / 差异率 |
| --- | ---: | ---: | ---: | ---: | ---: |
| 全端 | 37,780.05 | 32,386.15 | -5,393.90 / -14.28% | 37,032.96 | -747.09 / -1.98% |
| Web | 30,416.28 | 27,065.39 | -3,350.89 / -11.02% | 30,637.02 | +220.74 / +0.73% |
| App | 7,363.76 | 5,320.75 | -2,043.01 / -27.74% | 6,395.94 | -967.83 / -13.14% |

全端绝对差额缩小 86.15%，Web 缩小 93.41%，App 缩小 52.63%。全端的 -$747.09 是 Web +$220.74 与 App -$967.83 的净额，不能由全端接近推断每个端都已对齐。本结论是 11/30 单日直接比较，不代表所有日期或逐笔订单全集的一致性证明。

**基准可靠性：** `mc_prd.dwd_pollo_transaction_order_detail_view` 过滤 `p_date='20261130' AND is_valid_order=1 AND is_paid_amount=1 AND pay_type='RENEW'`，取 `SUM(amount_received_usd)`（实收美元，不扣后续退款）。视图共有 1,230 笔、1,226 位去重用户，付款记录 ID 无重复；全端及各端金额、订单数均与订单事实表完全一致，`RENEW` 金额也与 `sub_order_type_detail='RENEWAL_AUTO'` 对应金额一致。App 只汇总 iOS、Android，全端从原子端求和，未将 APP 汇总重复累计。

**旧表读取与看板一致：** 原样沿用 `server/modules/maxcompute/sql-templates.ts` 的 `renewal` 分支，来源 `mc_prd.ads_pollo_renewal_cohort_dip`，固定 `borderline_tag='汇总'`，端只取 WEB/APP、套餐和周期排除汇总，金额为 `SUM(renew_same_day_amount_usd)`，人数为 `SUM(renew_same_day_user_cnt)`。全端由 Web、App 求和。没有误用名字相近、按扣款日统计的 `renew_day_user_cnt`。

**新表取正确汇总：** `mc_prd.ads_pollo_transaction_renewal_cohort_daily_dip` 固定 `renew_stage='ALL' AND borderline_tag='ALL'`，本节取 `plan_tier='ALL' AND plan_cycle='ALL'`，端分别取 ALL/WEB/APP，金额使用 `renew_7d_auto_amount_usd`。

## 四字段与看板能力

| 新表字段 | 替换 / 新增用途 | 11/30 全端值 |
| --- | --- | ---: |
| `renew_7d_auto_amount_usd` | 替换 `renew_amount_usd`，7d 自动扣费续订金额 | 37,032.9585 |
| `renew_7d_auto_user_cnt` | 替换 `renew_user_cnt`，7d 自动扣费续订用户数 | 1,141 |
| `expire_user_cnt` | 替换到期人数；同一切片续订率分母 | 2,480 |
| `expire_amount_usd` | 新增应续金额；可计算金额续订率 | 84,750.9596 |

同一切片可继续使用三因子：到期人数 ×（7d 自动扣费人数 / 到期人数）×（7d 自动扣费金额 / 7d 自动扣费人数）= 7d 自动扣费金额。11/30 全端用户续订率 46.01%，人均自动扣费金额约 $32.46；金额续订率为 43.70%。零分母时返回缺失，不构造 0%。

新表保留日期、周/月/年周期、Ultra/Pro/Lite 档位、WEB/APP/IOS/ANDROID/ALL，可支持当前趋势和套餐三因子拆解，也能支持首续/复续等后续扩展。本轮四字段在所取 62 个切片均非空、非负，续订人数未超过到期人数，维度键无重复。

`expire_amount_usd` 是应续金额：套餐变更单优先用 SKU 标价，缺标价或本周期金额时有实收兜底；它不是“当日未收款”或“全部开启自动续订的人群应付金额”。当前 D1 续订显式数值列只有到期人数、续订人数、续订金额；新增应续金额必须落实到独立列和消费查询，不能仅留在 `fields_json` 里便宣称已支持。

## 必须一起改的读取与同步

1. **按粒度取汇总，不能跨套餐累加人数：** 新表 11/30 全端 ALL 到期人数为 2,480、自动续订人数为 1,141；套餐×周期明细相加分别为 2,486、1,143。Web 对应为 1,357/671，明细和为 1,359/672；App 对应为 1,123/470，明细和为 1,127/471。金额在部分切片存在 $0.0001 的独立四舍五入误差。整体取 `plan_tier='ALL' AND plan_cycle='ALL'`，按档位取对应档位且 `plan_cycle='ALL'`，按周期再取对应切片；全端直接取 `platform_type='ALL'`。当前 `sumRenewal`、`factorValues` 和报告取证仍直接 SUM 明细，必须同步改造，不能只把源表和字段名替换。
2. **保存汇总和明细，分开消费：** 建议独立 D1 表 `pollo_da_renewal_cohort_daily`，以日期×端×套餐档位×周期作为键（本轮固定阶段、擦边均 ALL）；同时保留四个原生指标及来源更新时间，API 将两个 7d 指标映射到现有续订接口。旧数据保留回滚。支付结果大盘继续作为订单视图对账基准，续订 cohort 使用新表指标，两个日期口径不强行制造相等。
3. **保留历史边界：** 新表 Web/App/全端从 2026-05-26 至 12-02 连续 191 日、无缺日；旧表 Web/App 从 04-25 至 12-02 连续 222 日。04-25—05-25 的 31 天不能用新表覆盖，建议旧源单独标记为历史版本，不与新源跨边界直接比较。iOS/Android 新表也都是 191 日。
4. **每日回刷近 40 日：** 生产 SQL 每日重写业务日及之前 39 个到期日。当前看板每日批次的续订任务只同步昨日，直接换表会把后续补入的 7d 扣费遗漏在 D1。应保持北京时间 08:00 启动，并将续订同步改为近 40 日滚动回刷；最新日期仍可按用户要求直接展示。初次迁移建议本地拉数、校验后导入新 D1 表，再切换接口、缓存、报告取证、数据说明与血缘。

## 生产逻辑依据

仓库 `awesomeaicode/pollo/bigdata_etl`，main 固定 commit `cfb53e551acfafdb4af32adc2f6e47348a91c053`（2026-12-03）。通过 CNB 只读归档取得完整快照；生产代码现位于 `bigdata_dw`，不是旧目录的长期本地副本。

- [新 ADS 生产逻辑](sources/Sq_ads_pollo_transaction_renewal_cohort_daily_dip.sql)：按到期日，要求有效实付、排除内部账号；自动扣费列限定下一周期第一笔 `pay_type='RENEW'`；端和商品维度来自本周期，支持 ALL 去重汇总，每日重写近 40 日。
- [订阅周期事实](sources/Sq_dwd_pollo_transaction_subscription_period_dip.sql)：下一周期取有效实付，提前一天续上纳入容差；应续金额包含 SKU 标价及实收兜底，不能解释成固定账单面额。
- [旧 ADS 生产逻辑](sources/Sq_ads_pollo_renewal_cohort_dip.sql) 与 [旧续费 DWS](sources/Sq_dws_pollo_transaction_subscription_renewal_dip.sql)：旧 ADS 使用 `*_legacy` 金额；`renew_same_day_*` 来自旧周期推进识别，没有新表同样的纯 RENEW 限制。新表限定实际自动扣费在业务含义上更符合本次要求，但本次未对两表逐笔差集作完整分摊，不把全部金额差异归因于某一个原因。
- [订单明细视图](sources/ddl_dwd_pollo_transaction_order_detail_view.sql)：订单事实联接累计快照和支付尝试；本次查询已经独立核对视图行数与金额，排除联表重复。

可重放证据：`01`—`04` 为实际执行的只读 SQL 与未截断结果，`05_comparison_20261130.csv` 和 `05_validation.json` 保存精确差额、校验及完整本地快照 SHA256；[抽取 SQL 草案](06_replacement_extract_draft.sql) 保留汇总切片和四个指标，尚未接入生产。
