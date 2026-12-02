# 广告投放日数据源切换（2026-12-02）

已获用户确认：使用首次访问/投放日起算的广告归因，接受注册人数与原注册日 Cohort 不同；本地拉取后同步远程 D1，并更新血缘。

- 上游：`mc_prd.ads_pollo_ad_attribution_delivery_daily_hip`。
- 新 D1：`pollo_da_ads_delivery_daily`；原 `pollo_da_ads_daily` 保留，供部署回滚使用。
- 日期：Web 首次访问日，无法回连时回退注册日；App 首次安装日。投放基本量按广告账户自然日。
- 注册分母：`reg_user_cnt_d0`，LTV/CAC 固定使用 D0 注册人数。D7 不提供。
- 当前完整范围：2026-01-01 至 2026-11-30（北京时间 T-2），334 天、246,588 行。
- 本地完整导出 SHA256：`0cdd5f1301dce813e286adb77b2a7192bb76ebedfe2009d71b005d1026f31988`；MaxCompute 实例/会话 `20261202040818101gexq2totdjm2`。
- 远程核对：668 个日期×端组合的行数与十项指标全部匹配，最大数值差为 0。D1 元数据记录在 `pollo_da_ads_delivery_import`。
- 日常更新：每天 08:00 启动；广告单独取 T-2，按三天一组由新到旧刷新最近 181 日，持久化续跑、按日事务发布。旧日期需另做周期对账/回补。
- 界面/数据字典/明细/报告证据/血缘已指向新表。血缘从 `/data-lineage.html` 进入，新投放图 `/lineage/operations.html`；原 `/assets/lineage/*` 资源保留给旧页面。

本地原始导出、SQLite 校验、77 份上传 SQL、远程验收和上一版完整静态资源都保存在被 Git 忽略的 `archives/ads-delivery-migration-20261202/`。

验证：59 项相关 Node 测试、类型检查与构建通过；严格设计 lint 为 0。扩展回归通过 217 项，另有 3 项因缺少 `archives/report-pipeline-stage2-2026-11-08/{web,app}-evidence.json` 未能执行。未补造历史样本。真实本地广告页面已验证投放日轴、D0 注册分母、未成熟窗口、国家渠道弹窗及 Escape 焦点恢复。

发布使用 `npm run deploy -- --previous-dist archives/ads-delivery-migration-20261202/current-release/dist`；上一版 937 个资源清单与线上核对一致，保留全部历史依赖。

回滚：恢复前一版应用代码即可读取原注册日表；不将旧注册日数据复制到新投放表，不在一张表中混用两种 Cohort 口径。
