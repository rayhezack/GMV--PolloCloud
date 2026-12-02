--@exclude_input=bigdata_dws.Sq_dwd_pollo_marketing_adjust_attribution_event_dip
--@exclude_input=bigdata_dws.Sq_dim_pollo_marketing_ad_channel_mapping_df
-- ====================================================================================================
-- ads_pollo_ad_attribution_delivery_daily_hip  广告投放日归因日报（投放日口径，小时更新）
-- 版本 v1.2（2026-11-18：末尾加首购付费用户数 D30 / D60 / D90 / D180 / D360，供订阅CAC / 订阅LTV）  v1.1（2026-11-18 加设备）  v1.0（2026-10-20）  本文件 = 表结构 + 口径说明 + ETL 加工；DataWorks 节点同名
-- 输入: 匹配底表 Sq_dws_pollo_ad_delivery_match_dip（凌晨挑行结果 + 收益快照，挂依赖）、花费 Sq_dws_pollo_ad_cost_daily_dip、
--       投放注册用户 Sq_dws_pollo_ad_delivery_reg_user_dip（白天的当前值）、支付外部表（白天找今天付过款的人）、
--       Adjust 安装事件 DWD（白天给近两天的安装挑行）、规则维（凌晨、白天都读）、Adjust 报表 2025 年安装 / 注册汇总
--       ods_pollo_adjust_report_install_cohort_dip（一次性回补的静态表，没有上游节点、不挂依赖；凌晨、白天都读）；
--       与注册日口径的 ads_pollo_ad_attribution_daily_dip 并行、互不影响
-- ====================================================================================================
--
-- 【定位】
--   回答「每个投放日花了多少钱，带来多少注册用户、多少收益」。一行 = 投放日 × 端 × 渠道 × 广告平台 × 国家 × 语言 × 设备（2026-11-18 加设备）。
--   设备：花费取花费 DWS 的设备（只有 Google 常规 / Google PMax / Bing 常规有，2025 年起；其余平台与 Bing PMax 记未知），用户取投放注册用户表的设备（当前值），
--         花费和人各按各的设备落行，不互相挑；App 的花费、人、安装一律不适用。
--   表结构用户 2026-10-14/15 定稿，10-19 贴定版（代码值不转小写）；10-20 定实现方式与注释更正（见【口径】【更新方式】）。
--
-- 【口径】
--   花费       花费 DWS 当天的行按 6 维加总（Web 只留投放同学名单 8 个平台 google/bing/yahoo/naver/meta/x/reddit/linkedin，App 全部平台）；
--              国家为空或 unknown 记「未知」，渠道、语言照花费 DWS（App 渠道「汇总」、语言「不适用」）。花费日是各广告账户时区的日期。
--   维度归属   维度都取花费侧（用户 2026-10-19 定「维度都取广告投放侧，花费表是主表」）。每个投放注册用户、每个安装挑一行花费，
--              用那一行的渠道 / 国家 / 语言；挑法见匹配底表 Sq_dws_pollo_ad_delivery_match_dip 头注释【口径】（四级找键 + 挑行 + 对不上记未知；Naver / Yahoo 对不上记 KR / JP），
--              本文件白天的挑行段与它逐字一致。退到第 4 级（同平台当天）的人按平台当天的花费结构分国家 / 语言，平台合计准、按国家 / 语言下钻是近似值；
--              安装与 2025 年 App 的 Adjust 汇总格子（安装、注册）没有国家 / 语言偏好，整格落在键内花费最多的一行、不按花费结构分摊
--              （Meta 的 Adjust 汇总没有 campaign，整天落在当天 Meta App 花费最多的国家，2025 年 App 不要按国家算 CAC / CPI）。Web 账户 5193099256（视频 DG）的 campaign 带来的 App 用户落 App Google 第 4 级，
--              钱和人分在两端（0605~0913 的历史，注册日报表同样分开）。
--   注册用户   reg_user_cnt_dN = 注册日 - 投放日 <= N 天的人数；_all 为全部。只含投放日 >= 20250101 的人（用户表从 2025 年注册的人起，更早的投放日 cohort 不完整）。
--              投放日：App = Adjust 首次安装日，Web = 首访日，回连不上首访的 Web 用户用注册日（2026-01~06 这类人占 51%~79%，07 月约 20%，08 月起 5%~7%；
--              2025 年约 43%~88%，因 2025-03 起匿名账号多数没记首访网址）。
--   收益       直接加总用户表的窗口列（窗口从投放日起算，毛支付不扣退款）；首购 GMV = 首次普通订阅 + 首次 API；
--              首购付费用户 = 该窗口首购订单数 > 0 的人数。与注册日报表口径不同（首购两类各取第一笔、GMV 取实时支付表、汇率取支付日前两天），两表不能直接对数。
--   安装数     Adjust 安装事件按安装日、adid 去重，network 经规则维 app 段取第一条命中、只算付费 network（照注册日报表）；只有 App 行有值，Web 为 NULL；
--              安装 DWD 从 20260101 起，更早的 App 行取 Adjust 报表汇总安装数（adj，比逐设备口径高约 6%；
--              20250215~0226、20250404~0414 Adjust 只记到约四成，这两段 App 没有花费）；Google 在 20250621~20251110 Adjust 没有
--              归因（花费经 Ad Spend 接入，$246,268 只对上 970 个安装），这段 Google App 的安装与注册为 NULL（用户 2026-10-21 定）。
--   没有花费的行 impressions / clicks / cost_usd 为 NULL（不是 0）；没有用户的行人数、收益为 0；2025 年 App 行没有逐人归因
--              （见用户表头注释【运维】口径 ③）：注册 D0 / D14 / D30 取 Adjust 报表注册转化汇总（adj；Adjust 窗口按安装或重归因后每 24 小时
--              累计、不是自然日；只在 2026-03 与逐人口径比过 D30：合计高约 7%、分渠道 -9%~+14%，D0 / D14 未校准），
--              只从 20250513 起有值（Google 的 20250621~20251110 除外，见上）：此前 Adjust 的注册事件时有时无（0109~0226、0326~0414、0424~0512 基本没记），更早为 NULL
--              （这段 App 花费 $5,821，占 2025 年 App 花费 0.4%；用户 2026-10-21 定）；注册 D60 及以上、收益、订单、首购为 NULL
--              （用户 2026-10-21 定收益留空）。
--   2025 年   2026-10-21 补入。花费全年 $558 万：Reddit、LinkedIn 2025 年仓里没有，X 只有 36 天，Bing / Meta / Naver 01-15 起，
--              Yahoo 04-23 起；App 6 月前以 Meta 为主，ASA 04-18、TikTok 04-23 起（Adjust 花费 2026-10-21 回补 20250101~0531），
--              Google 06-21 起。Web 注册 572 万人，投放日多数用注册日；约 39% 的人只能对到平台级（1~4 月几乎全部，Bing 1~8 月，Meta / Yahoo / Naver 全年），
--              国家 / 语言为近似值。
--              App 有花费与 Adjust 汇总的安装、注册 D0 / D14 / D30（注册 20250513 起），没有收益：跨端或跨 20260101 算 ROAS /
--              LTV / 首购 ROI 或 CAC 时，花费只取对应列非空的行（ROAS 等去掉 2025 年 App 行，约占 2025 年花费 24%；
--              D0~D30 的 CAC 与 CPI 去掉对应列为 NULL 的 App 行：20250513 前、Google 20250621~20251110）。
--              支付日早于 20260524 的非美元支付（2025 全年与 2026-01-01~05-23，按支付日算）都按 20260522 的汇率折算
--              （汇率表从这天起，之后按支付日前两天）。
--
-- 【更新方式】（用户 2026-10-20 定：每小时全量太贵；白天只算近两天，更早的投放日在前一天的累计值上加变化量，夜里全量；中间表越少越好）
--   参数 p_date=$[yyyymmdd]（定时那天）、run_hour=$[hh24]（定时那一小时，必须两位数，护栏校验）。
--   凌晨（run_hour < 07，依赖匹配底表 04:15，它跑完才开始）：按匹配底表 + 花费 + 2025 年 Adjust 汇总（每次现挑行）把 20250101 起全部投放日加总、
--     整表重写，即全量结果。
--   白天（07~22 点，同周期依赖用户表 :05、花费 DWS :15，都跑完才开始，实际约 :18 开跑）：
--     ① 昨天、今天两个投放日从头算：这两天的人都是昨天、今天注册的，连同两天的安装重新挑行，花费取当前值。
--     ② 更早的投放日 = 匹配底表里的凌晨值 + 变化的人（当前值 − 凌晨快照）。变化的人只有两类：昨天、今天注册的人（白天属性还会变，
--        重新挑行）；更早注册、今天 00:00 起有支付变化的人（投放与匹配字段在用户表里已冻结，沿用快照的键，只加收益差）。
--        白天每次都按此重写全部更早投放日分区（只重写有变化的分区不够：某人白天先落到某个日期、同一天又挪走或被删，
--        那个分区会停在上一小时的值；对抗测试 10-20 复现过）。
--     ③ 2025 年 App 的 Adjust 汇总凌晨、白天都现挑行（数据不再变，每次结果相同）。
--     变化量都相对凌晨快照算、不在上一小时结果上累加，每次结果只取决于匹配底表与当前输入：某小时失败重跑、两个整点叠跑
--     都不会重复加，04 点实例没成功也不影响白天出数。结果与同一时刻全量重算一致，
--     例外（都在次日凌晨全量时纠正）：白天补了更早日期的花费、或安装 DWD 补了昨天以前的分区；规则维、campaign 所属渠道白天才变；
--     用户表白天手工全量 / 重建（删掉、补进、改了冻结字段的更早注册的人白天都发现不了）。
--
-- 【运维】
--   调度  cron 04:15 + 07:15~22:15（10-20 用户定调度都不超过每小时 15 分，靠依赖等上游）。依赖：匹配底表（每天 04:15，日→小时：
--         当天所有实例等当天那一次跑完）；花费 DWS、投放注册用户表（小时对小时，都是 17 次，按顺序一一对应：04:15 对 DWS 00:15、
--         用户表 04:05，07:15 对 07:15、07:05……）；工作空间根节点。安装 DWD、规则维首行 --@exclude_input 不挂依赖；Adjust 2025 年汇总表是一次性静态表，没有上游节点，也不挂。匹配底表没跑完，当天一个实例都不会跑，靠「周期未完成」告警发现。
--   重跑  失败实例直接重跑，结果确定；每次运行都重写全部分区，与前面的实例成没成功无关。白天重跑了 04 点实例，
--         昨天、今天和更早投放日当天的变化会回到凌晨值，下一整点自动恢复。跨天没跑成的置成功即可，下一次运行就是完整结果。
--         不要整日补数（17 个实例会同时跑），也不要补历史日期（护栏会拦）。
--   上线  首灌：生产建表（本表与匹配底表）→ 跑匹配底表 → 跑本节点 04 点那一个周期（凌晨全量）；之后任一白天周期都可用来验收。
--         补 2025 年（2026-10-21）：开发库算好的花费 DWS、用户表 2025 年分区先拷生产 → 发布用户表、花费 DWS → 发布匹配底表并立刻
--         手工跑一次（快照里才有 2025 年的人）→ 再发布本节点并手工跑一次。本节点若先于新匹配底表运行，白天会写出 2025 年「有花费、
--         0 人」的 Web 行（快照里没有这些人，护栏拦不住）。用户表的 2025 年分区要在当天之内由新代码全量重写或手工拷入，否则匹配底表
--         护栏（用户表最早 etl_time 是今天）会失败。回滚：恢复旧代码后还要删掉本表、匹配底表、用户表、花费 DWS 的 2025 年分区，
--         再跑一次内表同步；旧代码不再写 2025 年分区，不删会一直留在报表里。
--         2025 年 App 取 Adjust 汇总（2026-10-21）：生产按 pollo/01_源系统数据/广告平台/Adjust/ddl_ods_pollo_adjust_report_install_cohort_dip.sql
--         建表（不要 LIKE 开发表，注释会是旧版）→ 开发库 2025 年 356 个分区整体拷入生产，核对分区数与安装、注册合计 → 再发布
--         本节点（先发布会编译失败；表空或分区不全由护栏 ④ 拦下）。只撤回这一步时恢复上一版代码、重跑本节点与内表同步即可，不删分区。
--   护栏  INSERT 前 FAILIF：run_hour 两位数；匹配底表今天重写过（快照不是今天的，白天的差额就会错）；花费 DWS 最近 16 天有数、用户表 2025 年起非空；
--         Adjust 2025 年汇总表 2025 年分区不少于 356 个（防表空或回补不全时 2025 年 App 安装、注册静默写成 0）。
--         不满足节点失败、不写表。
--   性能  白天约 4 分钟（10-20 生产实测约 3.5 分钟；10-21 开发库含 2025 年：白天 237 秒、凌晨 38 秒；加 2025 年 Adjust 汇总后
--         开发库凌晨约 158 秒、白天约 236 秒，均含排队），大头是重新挑行（近两天注册的人里约 4.5% 投放日更早，要展开上百天的花费候选）与
--         关联阶段的并行调度（曾出现几万行的阶段开 1,111 个并行）。下面的 SET 把关联 / 汇总阶段并行数封顶 64、读表分片调小到 32MB。
--
-- ----------------------------------------------------------------------------------------------------
-- DDL
-- CREATE TABLE IF NOT EXISTS ads_pollo_ad_attribution_delivery_daily_hip
-- (
--      stat_date                     DATE          COMMENT '统计日=投放日(北京时间):花费/点击/曝光=渠道后台花费日(各广告账户时区);安装数=当日App安装数;注册用户、订单、GMV按用户的投放日归属:App=Adjust首次安装日,Web=首访日,回连不上首访的Web用户用注册日(2026年1~6月这类用户占51%~79%,8月起约5%~7%;2025年约43%~88%,因2025-03起匿名账号多数没记首访网址;跨月对比注意)'
--     ,etl_time                      TIMESTAMP     COMMENT '更新时间;凌晨04:15与白天每小时都重写全部分区(白天:昨天、今天从头算,更早投放日=凌晨值+当天变化)'
--     ,source_end                    STRING        COMMENT '端:APP|WEB'
--     ,channel                       STRING        COMMENT '渠道:SEM|信息流|汇总|未知;取花费侧:Web按投放同学的账户名单划分,名单外Google按广告系列类型,Bing/Yahoo/Naver为SEM,Meta/X/Reddit/LinkedIn为信息流;Web只含投放同学名单里的8个平台(Google/Bing/Yahoo/Naver/Meta/X/Reddit/LinkedIn),Yandex与达人帖用户不进表;App一律为汇总(含Google iOS账户3088058125的w2a搜索/PMax花费),Web注册但归因来自App广告的用户也记汇总;对不上花费的用户按平台判,Google按campaign所属渠道,查不到为未知'
--     ,ad_platform                   STRING        COMMENT '广告平台码:google|bing|yahoo|naver|meta|x|reddit|linkedin|asa|tiktok|...;恒非空'
--     ,country                       STRING        COMMENT '国家ISO2(投放定向国);取花费侧:用户按投放日+端+平台+campaign+adgroup找花费行,依次退到同campaign、同平台同渠道、同平台当天;键内有「注册国家×首访语言」这一行就取它,否则取注册国家里花费最多的,否则取首访语言里花费最多的,否则取花费最多的;安装没有国家,取键内花费最多的;2025年App行的安装与注册(Adjust汇总)同样没有国家,整格落在键内花费最多的一行,不按花费结构分摊(Meta的Adjust汇总没有campaign,整天落在当天Meta App花费最多的国家),2025年App不要按国家算CAC/CPI;退到同平台当天的按平台当天花费结构分,按国家下钻为近似值;该源无国家维度或当天该平台没有花费时为未知;Naver一律KR、Yahoo一律JP(花费与对不上花费的用户都算,平台默认,用户2026-10-21定)'
--     ,language                      STRING        COMMENT '语言:en|ja|ko|es|de|fr|it|pt|ar|nl|id|tr|ru|zh|zh-TW|th|pl|da|nb|未知|不适用;取花费侧(着陆页路径判,判断不出来为未知;Yahoo=ja,Naver=ko);与country一起按同一花费行取,挑法见country;App为不适用;对不上花费的用户Web记未知(Naver/Yahoo也是,只有国家按平台默认记KR/JP)'
--     ,impressions                   BIGINT        COMMENT '曝光量;没有花费的行为NULL;Yahoo有花费但曝光为NULL'
--     ,clicks                        BIGINT        COMMENT '点击量;没有花费的行为NULL;Yahoo有花费但点击为NULL'
--     ,cost_usd                      DECIMAL(18,4) COMMENT '广告花费USD;花费日为各广告账户时区的日期;当日为截至本次更新的部分值(Web的Google/Bing/Naver等每小时采集,Yahoo、Adjust回传的App花费T+1),每天回刷近16天定稿;Kwai/Snapchat的0表示没有数据,不是没花钱;没有花费的行为NULL;2025年App行没有收益与D60及以上注册(注册D0~D30自20250513起有值),算ROAS/LTV/CAC等比值时花费只取对应列非空的行'
--     ,first_purchase_gmv_usd_d0     DECIMAL(18,6) COMMENT 'D0 首购GMV=首次普通订阅GMV+首次API credits GMV'
--     ,first_purchase_gmv_usd_d14    DECIMAL(18,6) COMMENT 'D14 首购GMV=首次普通订阅GMV+首次API credits GMV'
--     ,first_purchase_gmv_usd_all    DECIMAL(18,6) COMMENT '总 首购GMV(投放日至今累计)=首次普通订阅GMV+首次API credits GMV'
--     ,first_purchase_user_cnt_d0    BIGINT        COMMENT 'D0 首购付费用户数:有首次普通订阅或首次API credits的用户,按人去重'
--     ,first_purchase_user_cnt_d14   BIGINT        COMMENT 'D14 首购付费用户数:有首次普通订阅或首次API credits的用户,按人去重'
--     ,first_purchase_user_cnt_all   BIGINT        COMMENT '总 首购付费用户数(投放日至今累计):有首次普通订阅或首次API credits的用户,按人去重;2025年App行为NULL(归不到人,不是0)'
--     ,first_purchase_order_cnt_d0   BIGINT        COMMENT 'D0 首购订单数=首次普通订阅订单+首次API credits订单;一人最多2单'
--     ,first_purchase_order_cnt_d14  BIGINT        COMMENT 'D14 首购订单数=首次普通订阅订单+首次API credits订单;一人最多2单'
--     ,first_purchase_order_cnt_all  BIGINT        COMMENT '总 首购订单数(投放日至今累计)=首次普通订阅订单+首次API credits订单;一人最多2单'
--     ,first_sub_gmv_usd_d0          DECIMAL(18,6) COMMENT 'D0 首次普通订阅GMV:只取第一笔订阅新购,不含升级/续费'
--     ,first_sub_gmv_usd_d14         DECIMAL(18,6) COMMENT 'D14 首次普通订阅GMV:只取第一笔订阅新购,不含升级/续费'
--     ,first_sub_gmv_usd_all         DECIMAL(18,6) COMMENT '总 首次普通订阅GMV(投放日至今累计):只取第一笔订阅新购,不含升级/续费'
--     ,first_api_gmv_usd_d0          DECIMAL(18,6) COMMENT 'D0 首次API credits GMV'
--     ,first_api_gmv_usd_d14         DECIMAL(18,6) COMMENT 'D14 首次API credits GMV'
--     ,first_api_gmv_usd_all         DECIMAL(18,6) COMMENT '总 首次API credits GMV(投放日至今累计)'
--     ,reg_user_cnt_d0               BIGINT        COMMENT 'D0注册用户数;2025年App行为Adjust报表注册转化汇总(安装或重归因后24小时内,不是安装自然日;未与逐人口径校准;没有国家;Adjust缺数为NULL:20250513前、Google 20250621~20251110)'
--     ,reg_user_cnt_d14              BIGINT        COMMENT 'D14注册用户数;2025年App行为Adjust报表注册转化汇总(安装后14×24小时内;未校准;没有国家;20250513前、Google 20250621~20251110为NULL)'
--     ,reg_user_cnt_d30              BIGINT        COMMENT 'D30注册用户数;2025年App行为Adjust报表注册转化汇总(安装后30×24小时内;2026-03比逐人口径合计高约7%,分渠道-9%~+14%;没有国家;20250513前、Google 20250621~20251110为NULL)'
--     ,reg_user_cnt_d60              BIGINT        COMMENT 'D60注册用户数'
--     ,reg_user_cnt_d90              BIGINT        COMMENT 'D90注册用户数'
--     ,reg_user_cnt_d180             BIGINT        COMMENT 'D180注册用户数'
--     ,reg_user_cnt_d360             BIGINT        COMMENT 'D360注册用户数'
--     ,reg_user_cnt_all              BIGINT        COMMENT '总注册用户数(投放日至今累计);2025年App行为NULL(归不到人,不是0)'
--     ,gmv_usd_d0                    DECIMAL(18,6) COMMENT 'D0 GMV'
--     ,gmv_usd_d14                   DECIMAL(18,6) COMMENT 'D14 GMV'
--     ,gmv_usd_d30                   DECIMAL(18,6) COMMENT 'D30 GMV'
--     ,gmv_usd_d60                   DECIMAL(18,6) COMMENT 'D60 GMV'
--     ,gmv_usd_d90                   DECIMAL(18,6) COMMENT 'D90 GMV'
--     ,gmv_usd_d180                  DECIMAL(18,6) COMMENT 'D180 GMV'
--     ,gmv_usd_d360                  DECIMAL(18,6) COMMENT 'D360 GMV'
--     ,gmv_usd_all                   DECIMAL(18,6) COMMENT '总 GMV(投放日至今累计);2025年App行为NULL(归不到人,不是0)'
--     ,order_cnt_d0                  BIGINT        COMMENT 'D0 订单数'
--     ,order_cnt_d14                 BIGINT        COMMENT 'D14 订单数'
--     ,order_cnt_d30                 BIGINT        COMMENT 'D30 订单数'
--     ,order_cnt_d60                 BIGINT        COMMENT 'D60 订单数'
--     ,order_cnt_d90                 BIGINT        COMMENT 'D90 订单数'
--     ,order_cnt_d180                BIGINT        COMMENT 'D180 订单数'
--     ,order_cnt_d360                BIGINT        COMMENT 'D360 订单数'
--     ,order_cnt_all                 BIGINT        COMMENT '总 订单数(投放日至今累计)'
--     ,install_cnt                   BIGINT        COMMENT '当日安装数:统计日当天的App安装数(Adjust安装事件,adid去重,仅付费network);安装没有国家/语言,落在键内花费最多的一行,按国家看为近似值;Web为NULL表示不适用;20260101前App行为Adjust报表汇总安装数(没有逐设备数据,比逐设备口径高约6%;20250215~0226、0404~0414只记到约四成;Google 20250621~20251110 Adjust没有归因为NULL)'
--   -- ===== 2026-11-18 追加在末尾(ALTER TABLE ADD COLUMNS) =====
--     ,device_type                   STRING        COMMENT '设备:电脑|手机|平板|未知|不适用;花费按花费侧设备(只有Google常规/Google PMax/Bing常规有,2025年起;其余平台与Bing PMax的花费为未知),注册用户与收益按用户的设备(投放注册用户表device_type,首访网址设备参数优先、广告落地埋点与页面浏览操作系统补,2025-09前基本为未知);花费与人各按各的设备落行,同一设备内算CAC/ROAS才有意义;App的花费、人、安装一律为不适用'
--     ,first_purchase_user_cnt_d30   BIGINT        COMMENT 'D30 首购付费用户数:投放日后[0,30]天内有首次普通订阅或首次API credits的用户,按人去重;订阅CAC_30=花费/本列,订阅LTV_30=gmv_usd_d30/本列;2025年App行为NULL(2026-11-18加)'
--     ,first_purchase_user_cnt_d60   BIGINT        COMMENT 'D60 首购付费用户数:投放日后[0,60]天内有首次普通订阅或首次API credits的用户,按人去重;订阅CAC_60=花费/本列,订阅LTV_60=gmv_usd_d60/本列;2025年App行为NULL(2026-11-18加)'
--     ,first_purchase_user_cnt_d90   BIGINT        COMMENT 'D90 首购付费用户数:投放日后[0,90]天内有首次普通订阅或首次API credits的用户,按人去重;订阅CAC_90=花费/本列,订阅LTV_90=gmv_usd_d90/本列;2025年App行为NULL(2026-11-18加)'
--     ,first_purchase_user_cnt_d180  BIGINT        COMMENT 'D180 首购付费用户数:投放日后[0,180]天内有首次普通订阅或首次API credits的用户,按人去重;订阅CAC_180=花费/本列,订阅LTV_180=gmv_usd_d180/本列;2025年App行为NULL(2026-11-18加)'
--     ,first_purchase_user_cnt_d360  BIGINT        COMMENT 'D360 首购付费用户数:投放日后[0,360]天内有首次普通订阅或首次API credits的用户,按人去重;订阅CAC_360=花费/本列,订阅LTV_360=gmv_usd_d360/本列;2025年App行为NULL(2026-11-18加)'
-- )
-- COMMENT '广告投放日归因日报(与注册日归因的ads_pollo_ad_attribution_daily_dip并行,口径不同不能直接对数):一行=投放日×端×渠道×广告平台×国家×语言;维度取花费侧,用户按投放日+端+平台+campaign+adgroup(依次退到campaign、同平台同渠道、同平台当天)找花费行后取其渠道/国家/语言,对不上的进同平台国家与语言未知的行(Naver/Yahoo国家记KR/JP);花费按渠道后台花费日(各账户时区),安装数为当日App安装数,注册用户、订单、GMV按用户的投放日(App安装日/Web首访日,回连不上首访的Web用户用注册日,北京时间)归属;注册用户只算投放带来的,X、LinkedIn的Web有花费没有用户;渠道仅Web分SEM/信息流,App为汇总;_dN=投放日后0~N天累计,投放日后未满N天时为部分值,_all=投放日至今累计;比值先SUM再相除且分子分母取同一窗口:CAC_N=花费/注册用户_N(随所选时间周期),LTV_N=GMV_N/注册用户_N,ROAS_N=GMV_N/花费,首购ROI=首购GMV/花费(投放口径,>=1回本),首购客单价=首购GMV/首购付费用户;首购GMV/订单只有D0/D14/总三个窗口,首购付费用户数有D0/D14/D30/D60/D90/D180/D360/总八个窗口(订阅CAC_N=花费/首购付费用户_N,订阅LTV_N=GMV_N/首购付费用户_N);凌晨全量重算,白天每小时重算昨天、今天并在更早的投放日上加当天变化(新注册、新支付),与全量结果一致;当天App行的安装与注册次日才有数;投放日从20250101起;2025年App行没有逐人归因:安装与注册D0/D14/D30取Adjust报表汇总(没有国家/语言,只看平台合计,不要按国家算CAC/CPI;安装比逐设备口径高约6%,注册D30高约7%(分渠道-9%~+14%,D0/D14未校准);注册20250513起才有值,此前Adjust注册事件缺失为NULL;Google在20250621~20251110 Adjust没有归因,安装与注册为NULL),注册D60及以上、收益、订单、首购为NULL;跨端或跨20260101算ROAS/LTV/首购ROI、CAC或CPI时,花费只取对应列非空的行(ROAS等去掉2025年App行,约占2025年花费24%;D0~D30的CAC与CPI去掉对应列为NULL的App行);按p_date区间SUM,非快照表'
-- PARTITIONED BY (p_date STRING COMMENT '投放日 yyyymmdd;动态分区;每次运行重写全部分区')
-- ;
-- ----------------------------------------------------------------------------------------------------
-- ----------------------------------------------------------------------------------------------------
-- 第二部分 ETL 加工
-- 参数  : p_date=$[yyyymmdd]（定时那天）  run_hour=$[hh24]（定时那一小时）
-- ★外部表读法：白天读支付外部表，下面三个会话参数必须带（直读 Hologres 底层存储；直读不了就报错，不退回 JDBC；谓词下推）
-- ----------------------------------------------------------------------------------------------------
SET odps.sql.hive.compatible = true;
SET odps.table.api.enable.holo.table = true;
SET odps.table.api.allow.fallback.jdbc = false;
SET odps.external.holo.read.table.rules = {predicate_pushdown_mode:on};
-- 性能：关联 / 汇总阶段并行数封顶（数据量小，生产自动定的上千个并行全是调度开销）；读表分片调小，扫描多开并行
SET odps.stage.joiner.num = 64;
SET odps.stage.reducer.num = 64;
SET odps.stage.mapper.split.size = 32;

-- 护栏：任一条不满足，FAILIF 就让作业失败、节点不再往下执行 INSERT
--   ① run_hour 是两位小时数（字符串比较 '4' < '07' 为假，会静默走白天）；② 匹配底表今天重写过（白天的差额相对今天凌晨的快照算）；
--   ③ 花费 DWS 最近 16 天有数（2025 年分区一次补入后不再变，只查全表非空防不住清表重建）、投放注册用户表 2025 年起有数（防清表重建期间写出 0 花费，或白天把近两天注册的人全部减掉）
--   ④ Adjust 2025 年汇总表 2025 年分区不少于 356 个（一次性回补的静态表；防表空或回补不全时 2025 年 App 安装、注册静默写成 0）
SELECT  FAILIF(NOT COALESCE(    '${run_hour}' RLIKE '^([01][0-9]|2[0-3])$'
                            AND m.d = '${p_date}'
                            AND c.n > 0
                            AND u.n > 0
                            AND a.n >= 356, FALSE)
              ,'GUARD_FAIL: run_hour / match table not rebuilt today / empty cost DWS / empty user DWS / incomplete Adjust 2025 cohort') AS guard_ok
        ,m.d AS match_day, m.n AS n_match_rows, c.n AS n_cost_rows, u.n AS n_users, a.n AS n_adj_days
FROM    (SELECT TO_CHAR(MAX(etl_time),'yyyymmdd') AS d, COUNT(*) AS n FROM dws_pollo_ad_delivery_match_dip WHERE p_date >= '20250101') m
CROSS JOIN (SELECT COUNT(*) AS n FROM mc_prd.dws_pollo_ad_cost_daily_dip WHERE p_date >= TO_CHAR(DATEADD(TO_DATE('${p_date}','yyyymmdd'),-15,'dd'),'yyyymmdd')) c
CROSS JOIN (SELECT COUNT(*) AS n FROM mc_prd.dws_pollo_ad_delivery_reg_user_dip WHERE p_date >= '20250101') u
CROSS JOIN (SELECT COUNT(DISTINCT p_date) AS n FROM mc_prd.ods_pollo_adjust_report_install_cohort_dip WHERE p_date >= '20250101' AND p_date < '20260101') a
;

INSERT OVERWRITE TABLE ads_pollo_ad_attribution_delivery_daily_hip PARTITION (p_date)
-- ============================ 白天：变化的人 ============================
-- 今天 00:00 起有支付变化的人（与用户表白天增量同一来源；凌晨快照之后，用户表里更早注册的人只有这些人的收益会变）
WITH pay_uid AS
(
    SELECT  DISTINCT TRIM(user_id) AS uid
    FROM    mc_prd.ods_external_video_pollo_payment_records_sub_rt
    WHERE   '${run_hour}' >= '07'
    AND     date_updated >= CAST(TO_CHAR(TO_DATE('${p_date}','yyyymmdd'),'yyyy-mm-dd hh:mi:ss') AS TIMESTAMP)
    AND     NULLIF(TRIM(user_id),'') IS NOT NULL
)
-- 用户表当前值：① 昨天、今天注册的人（投放 / 匹配字段白天还会变，含今天新进的）② 更早注册、今天有支付变化的人（两段按注册日分区不重叠）
,cur AS
(
    SELECT  u.uid, u.p_date AS reg_ymd, TO_CHAR(u.delivery_date,'yyyymmdd') AS d, u.source_end AS e, u.ad_platform AS p
            ,u.campaign_id, u.adgroup_id, u.reg_country, u.visit_language, u.reg_lag_days
            ,u.gmv_usd_d0, u.gmv_usd_d14, u.gmv_usd_d30, u.gmv_usd_d60, u.gmv_usd_d90, u.gmv_usd_d180, u.gmv_usd_d360, u.gmv_usd_all
            ,u.order_cnt_d0, u.order_cnt_d14, u.order_cnt_d30, u.order_cnt_d60, u.order_cnt_d90, u.order_cnt_d180, u.order_cnt_d360, u.order_cnt_all
            ,u.first_sub_gmv_usd_d0, u.first_sub_gmv_usd_d14, u.first_sub_gmv_usd_all
            ,u.first_api_gmv_usd_d0, u.first_api_gmv_usd_d14, u.first_api_gmv_usd_all
            ,u.first_purchase_order_cnt_d0, u.first_purchase_order_cnt_d14, u.first_purchase_order_cnt_all, u.first_purchase_order_cnt_d30, u.first_purchase_order_cnt_d60, u.first_purchase_order_cnt_d90, u.first_purchase_order_cnt_d180, u.first_purchase_order_cnt_d360
    FROM    mc_prd.dws_pollo_ad_delivery_reg_user_dip u
    WHERE   '${run_hour}' >= '07'
    AND     u.p_date >= TO_CHAR(DATEADD(TO_DATE('${p_date}','yyyymmdd'),-1,'dd'),'yyyymmdd')
    AND     u.delivery_date >= DATE '2025-01-01'
    UNION ALL
    SELECT  u.uid, u.p_date AS reg_ymd, TO_CHAR(u.delivery_date,'yyyymmdd') AS d, u.source_end AS e, u.ad_platform AS p
            ,u.campaign_id, u.adgroup_id, u.reg_country, u.visit_language, u.reg_lag_days
            ,u.gmv_usd_d0, u.gmv_usd_d14, u.gmv_usd_d30, u.gmv_usd_d60, u.gmv_usd_d90, u.gmv_usd_d180, u.gmv_usd_d360, u.gmv_usd_all
            ,u.order_cnt_d0, u.order_cnt_d14, u.order_cnt_d30, u.order_cnt_d60, u.order_cnt_d90, u.order_cnt_d180, u.order_cnt_d360, u.order_cnt_all
            ,u.first_sub_gmv_usd_d0, u.first_sub_gmv_usd_d14, u.first_sub_gmv_usd_all
            ,u.first_api_gmv_usd_d0, u.first_api_gmv_usd_d14, u.first_api_gmv_usd_all
            ,u.first_purchase_order_cnt_d0, u.first_purchase_order_cnt_d14, u.first_purchase_order_cnt_all, u.first_purchase_order_cnt_d30, u.first_purchase_order_cnt_d60, u.first_purchase_order_cnt_d90, u.first_purchase_order_cnt_d180, u.first_purchase_order_cnt_d360
    FROM    mc_prd.dws_pollo_ad_delivery_reg_user_dip u
    LEFT SEMI JOIN pay_uid c ON c.uid = u.uid
    WHERE   '${run_hour}' >= '07'
    AND     u.p_date >= '20250101'
    AND     u.p_date < TO_CHAR(DATEADD(TO_DATE('${p_date}','yyyymmdd'),-1,'dd'),'yyyymmdd')
    AND     u.delivery_date >= DATE '2025-01-01'
)
-- 这些人的凌晨快照，再加上快照里昨天、今天注册、现在已不在用户表里的人（注册日 = 投放日 + reg_lag_days）
,snap AS
(
    SELECT  m.entity_id AS uid, m.p_date AS d, m.source_end AS e, m.channel, m.ad_platform AS p, m.country, m.language
            ,m.reg_lag_days
            ,m.gmv_usd_d0, m.gmv_usd_d14, m.gmv_usd_d30, m.gmv_usd_d60, m.gmv_usd_d90, m.gmv_usd_d180, m.gmv_usd_d360, m.gmv_usd_all
            ,m.order_cnt_d0, m.order_cnt_d14, m.order_cnt_d30, m.order_cnt_d60, m.order_cnt_d90, m.order_cnt_d180, m.order_cnt_d360, m.order_cnt_all
            ,m.first_sub_gmv_usd_d0, m.first_sub_gmv_usd_d14, m.first_sub_gmv_usd_all
            ,m.first_api_gmv_usd_d0, m.first_api_gmv_usd_d14, m.first_api_gmv_usd_all
            ,m.first_purchase_order_cnt_d0, m.first_purchase_order_cnt_d14, m.first_purchase_order_cnt_all, m.first_purchase_order_cnt_d30, m.first_purchase_order_cnt_d60, m.first_purchase_order_cnt_d90, m.first_purchase_order_cnt_d180, m.first_purchase_order_cnt_d360
    FROM    dws_pollo_ad_delivery_match_dip m
    LEFT SEMI JOIN cur c ON c.uid = m.entity_id
    WHERE   '${run_hour}' >= '07' AND m.p_date >= '20250101' AND m.entity_kind = 1
    UNION
    SELECT  m.entity_id AS uid, m.p_date AS d, m.source_end AS e, m.channel, m.ad_platform AS p, m.country, m.language
            ,m.reg_lag_days
            ,m.gmv_usd_d0, m.gmv_usd_d14, m.gmv_usd_d30, m.gmv_usd_d60, m.gmv_usd_d90, m.gmv_usd_d180, m.gmv_usd_d360, m.gmv_usd_all
            ,m.order_cnt_d0, m.order_cnt_d14, m.order_cnt_d30, m.order_cnt_d60, m.order_cnt_d90, m.order_cnt_d180, m.order_cnt_d360, m.order_cnt_all
            ,m.first_sub_gmv_usd_d0, m.first_sub_gmv_usd_d14, m.first_sub_gmv_usd_all
            ,m.first_api_gmv_usd_d0, m.first_api_gmv_usd_d14, m.first_api_gmv_usd_all
            ,m.first_purchase_order_cnt_d0, m.first_purchase_order_cnt_d14, m.first_purchase_order_cnt_all, m.first_purchase_order_cnt_d30, m.first_purchase_order_cnt_d60, m.first_purchase_order_cnt_d90, m.first_purchase_order_cnt_d180, m.first_purchase_order_cnt_d360
    FROM    dws_pollo_ad_delivery_match_dip m
    WHERE   '${run_hour}' >= '07' AND m.p_date >= '20250101' AND m.entity_kind = 1
    AND     TO_CHAR(DATEADD(TO_DATE(m.p_date,'yyyymmdd'), m.reg_lag_days, 'dd'),'yyyymmdd')
                >= TO_CHAR(DATEADD(TO_DATE('${p_date}','yyyymmdd'),-1,'dd'),'yyyymmdd')
)
-- 要重新挑行的人：昨天、今天注册的；快照里没有的；投放日和快照不同的（更早注册的人投放字段已冻结，正常不会出现）
,need AS
(
    SELECT  c.*
    FROM    cur c
    LEFT JOIN snap s ON s.uid = c.uid
    WHERE   c.reg_ymd >= TO_CHAR(DATEADD(TO_DATE('${p_date}','yyyymmdd'),-1,'dd'),'yyyymmdd')
    OR      s.uid IS NULL
    OR      s.d <> c.d
)
-- 近两天的 App 安装（昨天的花费白天还在变；今天的安装分区明天才落）：照注册日报表——按安装日、adid 去重，network 经规则维 app 段取第一条命中，只算付费 network
-- 规则维凌晨、白天都读（2025 年 Adjust 汇总两种模式都要用）；安装段只在白天读安装 DWD
,rules_app AS
(
    SELECT  rule_id, priority, network_pattern, platform, is_paid
    FROM    mc_prd.dim_pollo_marketing_ad_channel_mapping_df
    WHERE   source_end = 'app' AND match_type = 'network' AND network_pattern IS NOT NULL
)
,inst AS
(
    SELECT  d, adid, campaign_id, adgroup_id
            ,CASE platform
                  WHEN '谷歌' THEN 'google' WHEN 'Youtube' THEN 'google' WHEN 'Bing' THEN 'bing' WHEN 'Yahoo' THEN 'yahoo'
                  WHEN 'Yandex' THEN 'yandex' WHEN 'Naver' THEN 'naver' WHEN 'Meta' THEN 'meta' WHEN 'TK' THEN 'tiktok'
                  WHEN 'Apple' THEN 'asa' WHEN 'Appier' THEN 'appier' WHEN 'MTG' THEN 'mtg' WHEN 'X' THEN 'x'
                  WHEN 'Reddit' THEN 'reddit' WHEN 'Linkedin' THEN 'linkedin' WHEN 'Snapchat' THEN 'snapchat' WHEN 'Kwai' THEN 'kwai'
                  ELSE CAST(NULL AS STRING) END                                         AS p
    FROM    (
                SELECT  /*+ MAPJOIN(r) */ i.d, i.adid, i.campaign_id, i.adgroup_id, r.platform, r.is_paid
                        ,ROW_NUMBER() OVER (PARTITION BY i.d, i.adid ORDER BY r.priority, r.rule_id, i.campaign_id, i.adgroup_id) AS rn
                FROM    (
                            SELECT  e.p_date AS d, e.mmp_ad_adid AS adid, e.mmp_ad_network_name AS network
                                    ,NULLIF(REGEXP_EXTRACT(e.mmp_ad_campaign_name,'\\((\\d+)\\)\\s*$',1),'') AS campaign_id
                                    ,NULLIF(REGEXP_EXTRACT(e.mmp_ad_adgroup_name, '\\((\\d+)\\)\\s*$',1),'') AS adgroup_id
                            FROM    mc_prd.dwd_pollo_marketing_adjust_attribution_event_dip e
                            WHERE   '${run_hour}' >= '07'
                            AND     e.p_date >= TO_CHAR(DATEADD(TO_DATE('${p_date}','yyyymmdd'),-1,'dd'),'yyyymmdd')
                            AND     e.p_date <= '${p_date}'
                            AND     NULLIF(TRIM(e.mmp_ad_adid),'') IS NOT NULL
                            AND     LOWER(TRIM(e.mmp_ad_activity_kind)) = 'install'
                        ) i
                JOIN    rules_app r ON i.network LIKE r.network_pattern
            ) t
    WHERE   rn = 1 AND is_paid = 'Y'
)
-- 2025 年 App：没有逐设备归因（安装 DWD 与 Adjust 设备映射都从 2026 年起），安装数与注册 D0 / D14 / D30 取 Adjust 报表汇总
--   （用户 2026-10-21 定；口径见 ods_pollo_adjust_report_install_cohort_dip 表注释：安装比逐设备口径高约 6%，注册 D30 高约 7%）；
--   注册数只用 20250513 起的（此前 Adjust 注册事件缺失）；Google 20250621~20251110 Adjust 没有归因，安装与注册都不用；
--   都在最后 SELECT 按 app_reg_na / app_inst_na 置 NULL。
--   每个「安装日 × network × campaign × adgroup」格子当一个实体（kind=A，无国家 / 语言偏好，同安装），network 经规则维 app 段取第一条命中，
--   只算付费 network；注册事件 2026-01 前后改名，两组相加。凌晨、白天都算（2025 年数据不再变，每次结果相同）。
,adj AS
(
    SELECT  CONCAT('A#', d, '#', network, '#', NVL(campaign_id, ''), '#', NVL(adgroup_id, '')) AS id
            ,d, campaign_id, adgroup_id
            ,CASE platform
                  WHEN '谷歌' THEN 'google' WHEN 'Youtube' THEN 'google' WHEN 'Bing' THEN 'bing' WHEN 'Yahoo' THEN 'yahoo'
                  WHEN 'Yandex' THEN 'yandex' WHEN 'Naver' THEN 'naver' WHEN 'Meta' THEN 'meta' WHEN 'TK' THEN 'tiktok'
                  WHEN 'Apple' THEN 'asa' WHEN 'Appier' THEN 'appier' WHEN 'MTG' THEN 'mtg' WHEN 'X' THEN 'x'
                  WHEN 'Reddit' THEN 'reddit' WHEN 'Linkedin' THEN 'linkedin' WHEN 'Snapchat' THEN 'snapchat' WHEN 'Kwai' THEN 'kwai'
                  ELSE CAST(NULL AS STRING) END                                         AS p
            ,installs, reg_d0, reg_d14, reg_d30
    FROM    (
                SELECT  /*+ MAPJOIN(r) */ a.d, a.network, a.campaign_id, a.adgroup_id, r.platform, r.is_paid
                        ,a.installs, a.reg_d0, a.reg_d14, a.reg_d30
                        ,ROW_NUMBER() OVER (PARTITION BY a.d, a.network, a.campaign_id, a.adgroup_id ORDER BY r.priority, r.rule_id) AS rn
                FROM    (
                            SELECT  p_date AS d, network
                                    ,NULLIF(NULLIF(TRIM(campaign_id_network), ''), 'unknown') AS campaign_id
                                    ,NULLIF(NULLIF(TRIM(adgroup_id_network), ''), 'unknown')  AS adgroup_id
                                    ,SUM(installs)                                                           AS installs
                                    ,SUM(registration_d0_conversions + registration_success_d0_conversions)   AS reg_d0
                                    ,SUM(registration_d14_conversions + registration_success_d14_conversions) AS reg_d14
                                    ,SUM(registration_d30_conversions + registration_success_d30_conversions) AS reg_d30
                            FROM    mc_prd.ods_pollo_adjust_report_install_cohort_dip
                            WHERE   p_date >= '20250101' AND p_date < '20260101' AND network IS NOT NULL
                            GROUP BY p_date, network, NULLIF(NULLIF(TRIM(campaign_id_network), ''), 'unknown'), NULLIF(NULLIF(TRIM(adgroup_id_network), ''), 'unknown')
                        ) a
                JOIN    rules_app r ON a.network LIKE r.network_pattern
            ) t
    WHERE   rn = 1 AND is_paid = 'Y'
)
-- 待挑行的实体：用户（kind=U，带国家 / 语言偏好）、安装（kind=I，无偏好）与 2025 年 Adjust 汇总格子（kind=A，无偏好）
,ent AS
(
    SELECT  uid AS id, 'U' AS kind, d, e, p, campaign_id, adgroup_id, reg_country AS pref_country, visit_language AS pref_language
    FROM    need
    UNION ALL
    SELECT  CONCAT(d, '#', adid) AS id, 'I' AS kind, d, 'APP' AS e, p, campaign_id, adgroup_id
            ,CAST(NULL AS STRING) AS pref_country, CAST(NULL AS STRING) AS pref_language
    FROM    inst
    WHERE   p IS NOT NULL
    UNION ALL
    SELECT  id, 'A' AS kind, d, 'APP' AS e, p, campaign_id, adgroup_id
            ,CAST(NULL AS STRING) AS pref_country, CAST(NULL AS STRING) AS pref_language
    FROM    adj
    WHERE   p IS NOT NULL
)
-- ============================ 花费 ============================
,cost_base AS
(
    SELECT  c.p_date                                                                        AS d
            ,c.source_end                                                                   AS e
            ,c.ad_platform                                                                  AS p
            ,c.campaign_id
            ,c.adgroup_id
            ,NVL(c.channel, '未知')                                                         AS channel
            ,IF(NVL(LOWER(TRIM(c.country)), 'unknown') IN ('', 'unknown'), '未知', c.country) AS country
            ,NVL(c.language, '未知')                                                        AS language
            ,c.impressions, c.clicks, c.cost_usd
            -- 2026-11-18 加设备（只给下面 cost_agg 用，挑行不看设备；匹配底表、自然日用户明细的 cost_base 没有这一列）：
            --   App 一律不适用（与 App 的人、安装一致）；Web 照花费 DWS，NULL（该源无设备维）记未知
            ,IF(c.source_end = 'APP', '不适用', NVL(c.device_type, '未知'))                  AS dv
    FROM    mc_prd.dws_pollo_ad_cost_daily_dip c
    WHERE   c.p_date >= '20250101' AND c.p_date <= '${p_date}'
    AND     (c.source_end = 'APP' OR c.ad_platform IN ('google','bing','yahoo','naver','meta','x','reddit','linkedin'))
)
-- 用户设备（2026-11-18 加）：取投放注册用户表当前值（凌晨、白天同一口径，快照与当前值用同一个设备，变化量正负抵消不错位）；
--   App 归因的人为不适用，表里没有的记未知
,udev AS
(
    SELECT  uid, NVL(device_type, '未知') AS dv
    FROM    mc_prd.dws_pollo_ad_delivery_reg_user_dip
    WHERE   p_date >= '20250101'
)
-- campaign → 渠道（2025 年起全部花费；一个 campaign 只属于一个账户、一种渠道），给第 3 级兜底和对不上的 Google 用户判渠道
,camp_ch AS
(
    SELECT  source_end AS e, ad_platform AS p, campaign_id, MAX(channel) AS ch
    FROM    mc_prd.dws_pollo_ad_cost_daily_dip
    WHERE   '${run_hour}' >= '07' AND p_date >= '20250101' AND campaign_id IS NOT NULL
    GROUP BY source_end, ad_platform, campaign_id
)
-- ============================ 挑行（凌晨只有 2025 年 Adjust 汇总格子，白天再加近两天的人和安装；与匹配底表逐字一致，只是实体换成上面的 ent、花费行只取这些实体的日期与端）============================
,cost_ent AS
(
    SELECT  b.*
    FROM    cost_base b
    LEFT SEMI JOIN (SELECT DISTINCT d, e FROM ent) x ON x.d = b.d AND x.e = b.e   -- 挑行只用同一端的花费行
)
,cand AS
(
    SELECT  d, e, p, 1 AS lvl, campaign_id AS k1, adgroup_id AS k2, channel, country, language, SUM(cost_usd) AS cost
    FROM    cost_ent
    WHERE   campaign_id IS NOT NULL AND adgroup_id IS NOT NULL
    GROUP BY d, e, p, campaign_id, adgroup_id, channel, country, language
    UNION ALL
    SELECT  d, e, p, 2 AS lvl, campaign_id AS k1, '*' AS k2, channel, country, language, SUM(cost_usd) AS cost
    FROM    cost_ent
    WHERE   campaign_id IS NOT NULL
    GROUP BY d, e, p, campaign_id, channel, country, language
    UNION ALL
    SELECT  d, e, p, 3 AS lvl, channel AS k1, '*' AS k2, channel, country, language, SUM(cost_usd) AS cost
    FROM    cost_ent
    GROUP BY d, e, p, channel, country, language
    UNION ALL
    SELECT  d, e, p, 4 AS lvl, '*' AS k1, '*' AS k2, channel, country, language, SUM(cost_usd) AS cost
    FROM    cost_ent
    GROUP BY d, e, p, channel, country, language
)
,c_best AS
(
    SELECT  d, e, p, lvl, k1, k2, channel, country, language
    FROM    (
                SELECT  d, e, p, lvl, k1, k2, channel, country, language
                        ,ROW_NUMBER() OVER (PARTITION BY d, e, p, lvl, k1, k2 ORDER BY cost DESC, country, language, channel) AS rn
                FROM    cand
            ) t
    WHERE   rn = 1
)
,c_ctry AS
(
    SELECT  d, e, p, lvl, k1, k2, channel, country, language
    FROM    (
                SELECT  d, e, p, lvl, k1, k2, channel, country, language
                        ,ROW_NUMBER() OVER (PARTITION BY d, e, p, lvl, k1, k2, country ORDER BY cost DESC, language, channel) AS rn
                FROM    cand
            ) t
    WHERE   rn = 1
)
,c_lang AS
(
    SELECT  d, e, p, lvl, k1, k2, channel, country, language
    FROM    (
                SELECT  d, e, p, lvl, k1, k2, channel, country, language
                        ,ROW_NUMBER() OVER (PARTITION BY d, e, p, lvl, k1, k2, language ORDER BY cost DESC, country, channel) AS rn
                FROM    cand
            ) t
    WHERE   rn = 1
)
,c_pair AS
(
    SELECT  d, e, p, lvl, k1, k2, channel, country, language
    FROM    (
                SELECT  d, e, p, lvl, k1, k2, channel, country, language
                        ,ROW_NUMBER() OVER (PARTITION BY d, e, p, lvl, k1, k2, country, language ORDER BY cost DESC, channel) AS rn
                FROM    cand
            ) t
    WHERE   rn = 1
)
,ent_key AS
(
    SELECT  id, 1 AS lvl, d, e, p, campaign_id AS k1, adgroup_id AS k2 FROM ent WHERE campaign_id IS NOT NULL AND adgroup_id IS NOT NULL
    UNION ALL
    SELECT  id, 2 AS lvl, d, e, p, campaign_id AS k1, '*' AS k2 FROM ent WHERE campaign_id IS NOT NULL
    UNION ALL
    SELECT  n.id, 3 AS lvl, n.d, n.e, n.p, c.ch AS k1, '*' AS k2
    FROM    ent n
    JOIN    camp_ch c ON c.e = n.e AND c.p = n.p AND c.campaign_id = n.campaign_id
    UNION ALL
    SELECT  id, 4 AS lvl, d, e, p, '*' AS k1, '*' AS k2 FROM ent
)
,ent_lvl AS
(
    SELECT  k.id, MIN(k.lvl) AS lvl
    FROM    ent_key k
    JOIN    c_best b ON b.d = k.d AND b.e = k.e AND b.p = k.p AND b.lvl = k.lvl AND b.k1 = k.k1 AND b.k2 = k.k2
    GROUP BY k.id
)
,ent_pick AS
(
    SELECT  n.id, n.kind, n.d, n.e, n.p
            ,CASE WHEN l.lvl IS NULL THEN
                       CASE WHEN n.e = 'APP' THEN '汇总'
                            WHEN n.p IN ('bing','yahoo','naver') THEN 'SEM'
                            WHEN n.p IN ('meta','x','reddit','linkedin') THEN '信息流'
                            ELSE NVL(cc.ch, '未知') END
                  WHEN pr.d IS NOT NULL THEN pr.channel
                  WHEN ct.d IS NOT NULL THEN ct.channel
                  WHEN lg.d IS NOT NULL THEN lg.channel
                  ELSE b.channel END                                                     AS channel
            ,CASE WHEN l.lvl IS NULL THEN CASE n.p WHEN 'naver' THEN 'KR' WHEN 'yahoo' THEN 'JP' ELSE '未知' END   -- 平台默认（用户 2026-10-21 定）
                  WHEN pr.d IS NOT NULL THEN pr.country
                  WHEN ct.d IS NOT NULL THEN ct.country
                  WHEN lg.d IS NOT NULL THEN lg.country
                  ELSE b.country END                                                     AS country
            ,CASE WHEN l.lvl IS NULL THEN IF(n.e = 'APP', '不适用', '未知')
                  WHEN pr.d IS NOT NULL THEN pr.language
                  WHEN ct.d IS NOT NULL THEN ct.language
                  WHEN lg.d IS NOT NULL THEN lg.language
                  ELSE b.language END                                                    AS language
    FROM    ent n
    LEFT JOIN ent_lvl l ON l.id = n.id
    LEFT JOIN ent_key k ON k.id = n.id AND k.lvl = l.lvl
    LEFT JOIN c_best b  ON b.d = k.d AND b.e = k.e AND b.p = k.p AND b.lvl = k.lvl AND b.k1 = k.k1 AND b.k2 = k.k2
    LEFT JOIN c_pair pr ON pr.d = k.d AND pr.e = k.e AND pr.p = k.p AND pr.lvl = k.lvl AND pr.k1 = k.k1 AND pr.k2 = k.k2
                       AND pr.country = n.pref_country AND pr.language = n.pref_language
    LEFT JOIN c_ctry ct ON ct.d = k.d AND ct.e = k.e AND ct.p = k.p AND ct.lvl = k.lvl AND ct.k1 = k.k1 AND ct.k2 = k.k2
                       AND ct.country = n.pref_country
    LEFT JOIN c_lang lg ON lg.d = k.d AND lg.e = k.e AND lg.p = k.p AND lg.lvl = k.lvl AND lg.k1 = k.k1 AND lg.k2 = k.k2
                       AND lg.language = n.pref_language
    LEFT JOIN camp_ch cc ON cc.e = n.e AND cc.p = n.p AND cc.campaign_id = n.campaign_id
)
-- ============================ 白天：变化量（只落在前天及更早的投放日）============================
-- 当前所在的键：重挑过的取挑行结果；其余（更早注册、只是付了款）投放与匹配字段冻结，沿用快照的键
,delta AS
(
    SELECT  NVL(k.d, s.d) AS d, NVL(k.e, s.e) AS e, NVL(k.channel, s.channel) AS channel, NVL(k.p, s.p) AS p
            ,NVL(k.country, s.country) AS country, NVL(k.language, s.language) AS language
            ,IF(NVL(k.e, s.e) = 'APP', '不适用', NVL(v.dv, '未知')) AS dv
            ,1 AS sgn, c.reg_lag_days
            ,c.gmv_usd_d0, c.gmv_usd_d14, c.gmv_usd_d30, c.gmv_usd_d60, c.gmv_usd_d90, c.gmv_usd_d180, c.gmv_usd_d360, c.gmv_usd_all
            ,c.order_cnt_d0, c.order_cnt_d14, c.order_cnt_d30, c.order_cnt_d60, c.order_cnt_d90, c.order_cnt_d180, c.order_cnt_d360, c.order_cnt_all
            ,c.first_sub_gmv_usd_d0, c.first_sub_gmv_usd_d14, c.first_sub_gmv_usd_all
            ,c.first_api_gmv_usd_d0, c.first_api_gmv_usd_d14, c.first_api_gmv_usd_all
            ,c.first_purchase_order_cnt_d0, c.first_purchase_order_cnt_d14, c.first_purchase_order_cnt_all, c.first_purchase_order_cnt_d30, c.first_purchase_order_cnt_d60, c.first_purchase_order_cnt_d90, c.first_purchase_order_cnt_d180, c.first_purchase_order_cnt_d360
    FROM    cur c
    LEFT JOIN ent_pick k ON k.kind = 'U' AND k.id = c.uid
    LEFT JOIN snap s     ON s.uid = c.uid
    LEFT JOIN udev v     ON v.uid = c.uid
    WHERE   NVL(k.d, s.d) < TO_CHAR(DATEADD(TO_DATE('${p_date}','yyyymmdd'),-1,'dd'),'yyyymmdd')
    UNION ALL
    SELECT  s.d, s.e, s.channel, s.p, s.country, s.language
            ,IF(s.e = 'APP', '不适用', NVL(v.dv, '未知')) AS dv
            ,-1 AS sgn, s.reg_lag_days
            ,s.gmv_usd_d0, s.gmv_usd_d14, s.gmv_usd_d30, s.gmv_usd_d60, s.gmv_usd_d90, s.gmv_usd_d180, s.gmv_usd_d360, s.gmv_usd_all
            ,s.order_cnt_d0, s.order_cnt_d14, s.order_cnt_d30, s.order_cnt_d60, s.order_cnt_d90, s.order_cnt_d180, s.order_cnt_d360, s.order_cnt_all
            ,s.first_sub_gmv_usd_d0, s.first_sub_gmv_usd_d14, s.first_sub_gmv_usd_all
            ,s.first_api_gmv_usd_d0, s.first_api_gmv_usd_d14, s.first_api_gmv_usd_all
            ,s.first_purchase_order_cnt_d0, s.first_purchase_order_cnt_d14, s.first_purchase_order_cnt_all, s.first_purchase_order_cnt_d30, s.first_purchase_order_cnt_d60, s.first_purchase_order_cnt_d90, s.first_purchase_order_cnt_d180, s.first_purchase_order_cnt_d360
    FROM    snap s
    LEFT JOIN udev v ON v.uid = s.uid
    WHERE   s.d < TO_CHAR(DATEADD(TO_DATE('${p_date}','yyyymmdd'),-1,'dd'),'yyyymmdd')
)
-- ============================ 加总（凌晨与白天同一套：每人一行带正负号）============================
-- 用户：凌晨 = 匹配底表全部；白天 = ① 近两天重挑的人 + ② 全部更早投放日的匹配底表凌晨值与变化量
,usr_rows AS
(
    SELECT  m.p_date AS d, m.source_end AS e, m.channel, m.ad_platform AS p, m.country, m.language
            ,IF(m.source_end = 'APP', '不适用', NVL(v.dv, '未知')) AS dv
            ,1 AS sgn, m.reg_lag_days
            ,m.gmv_usd_d0, m.gmv_usd_d14, m.gmv_usd_d30, m.gmv_usd_d60, m.gmv_usd_d90, m.gmv_usd_d180, m.gmv_usd_d360, m.gmv_usd_all
            ,m.order_cnt_d0, m.order_cnt_d14, m.order_cnt_d30, m.order_cnt_d60, m.order_cnt_d90, m.order_cnt_d180, m.order_cnt_d360, m.order_cnt_all
            ,m.first_sub_gmv_usd_d0, m.first_sub_gmv_usd_d14, m.first_sub_gmv_usd_all
            ,m.first_api_gmv_usd_d0, m.first_api_gmv_usd_d14, m.first_api_gmv_usd_all
            ,m.first_purchase_order_cnt_d0, m.first_purchase_order_cnt_d14, m.first_purchase_order_cnt_all, m.first_purchase_order_cnt_d30, m.first_purchase_order_cnt_d60, m.first_purchase_order_cnt_d90, m.first_purchase_order_cnt_d180, m.first_purchase_order_cnt_d360
    FROM    dws_pollo_ad_delivery_match_dip m
    LEFT JOIN udev v ON v.uid = m.entity_id
    WHERE   m.p_date >= '20250101' AND m.entity_kind = 1
    AND     ('${run_hour}' < '07' OR m.p_date < TO_CHAR(DATEADD(TO_DATE('${p_date}','yyyymmdd'),-1,'dd'),'yyyymmdd'))
    UNION ALL
    SELECT  k.d, k.e, k.channel, k.p, k.country, k.language
            ,IF(k.e = 'APP', '不适用', NVL(v.dv, '未知')) AS dv
            ,1 AS sgn, n.reg_lag_days
            ,n.gmv_usd_d0, n.gmv_usd_d14, n.gmv_usd_d30, n.gmv_usd_d60, n.gmv_usd_d90, n.gmv_usd_d180, n.gmv_usd_d360, n.gmv_usd_all
            ,n.order_cnt_d0, n.order_cnt_d14, n.order_cnt_d30, n.order_cnt_d60, n.order_cnt_d90, n.order_cnt_d180, n.order_cnt_d360, n.order_cnt_all
            ,n.first_sub_gmv_usd_d0, n.first_sub_gmv_usd_d14, n.first_sub_gmv_usd_all
            ,n.first_api_gmv_usd_d0, n.first_api_gmv_usd_d14, n.first_api_gmv_usd_all
            ,n.first_purchase_order_cnt_d0, n.first_purchase_order_cnt_d14, n.first_purchase_order_cnt_all, n.first_purchase_order_cnt_d30, n.first_purchase_order_cnt_d60, n.first_purchase_order_cnt_d90, n.first_purchase_order_cnt_d180, n.first_purchase_order_cnt_d360
    FROM    ent_pick k
    JOIN    need n ON n.uid = k.id
    LEFT JOIN udev v ON v.uid = n.uid
    WHERE   k.kind = 'U'
    AND     k.d >= TO_CHAR(DATEADD(TO_DATE('${p_date}','yyyymmdd'),-1,'dd'),'yyyymmdd')
    UNION ALL
    SELECT  d, e, channel, p, country, language, dv, sgn, reg_lag_days
            ,gmv_usd_d0, gmv_usd_d14, gmv_usd_d30, gmv_usd_d60, gmv_usd_d90, gmv_usd_d180, gmv_usd_d360, gmv_usd_all
            ,order_cnt_d0, order_cnt_d14, order_cnt_d30, order_cnt_d60, order_cnt_d90, order_cnt_d180, order_cnt_d360, order_cnt_all
            ,first_sub_gmv_usd_d0, first_sub_gmv_usd_d14, first_sub_gmv_usd_all
            ,first_api_gmv_usd_d0, first_api_gmv_usd_d14, first_api_gmv_usd_all
            ,first_purchase_order_cnt_d0, first_purchase_order_cnt_d14, first_purchase_order_cnt_all, first_purchase_order_cnt_d30, first_purchase_order_cnt_d60, first_purchase_order_cnt_d90, first_purchase_order_cnt_d180, first_purchase_order_cnt_d360
    FROM    delta
)
,usr_agg AS
(
    SELECT  d, e, channel, p, country, language, dv
            ,SUM(IF(reg_lag_days <= 0,   sgn, 0))                 AS reg_user_cnt_d0
            ,SUM(IF(reg_lag_days <= 14,  sgn, 0))                 AS reg_user_cnt_d14
            ,SUM(IF(reg_lag_days <= 30,  sgn, 0))                 AS reg_user_cnt_d30
            ,SUM(IF(reg_lag_days <= 60,  sgn, 0))                 AS reg_user_cnt_d60
            ,SUM(IF(reg_lag_days <= 90,  sgn, 0))                 AS reg_user_cnt_d90
            ,SUM(IF(reg_lag_days <= 180, sgn, 0))                 AS reg_user_cnt_d180
            ,SUM(IF(reg_lag_days <= 360, sgn, 0))                 AS reg_user_cnt_d360
            ,SUM(sgn)                                             AS reg_user_cnt_all
            ,SUM(sgn * gmv_usd_d0)   AS gmv_usd_d0,   SUM(sgn * gmv_usd_d14)  AS gmv_usd_d14,  SUM(sgn * gmv_usd_d30)  AS gmv_usd_d30
            ,SUM(sgn * gmv_usd_d60)  AS gmv_usd_d60,  SUM(sgn * gmv_usd_d90)  AS gmv_usd_d90,  SUM(sgn * gmv_usd_d180) AS gmv_usd_d180
            ,SUM(sgn * gmv_usd_d360) AS gmv_usd_d360, SUM(sgn * gmv_usd_all)  AS gmv_usd_all
            ,SUM(sgn * order_cnt_d0)   AS order_cnt_d0,   SUM(sgn * order_cnt_d14)  AS order_cnt_d14,  SUM(sgn * order_cnt_d30)  AS order_cnt_d30
            ,SUM(sgn * order_cnt_d60)  AS order_cnt_d60,  SUM(sgn * order_cnt_d90)  AS order_cnt_d90,  SUM(sgn * order_cnt_d180) AS order_cnt_d180
            ,SUM(sgn * order_cnt_d360) AS order_cnt_d360, SUM(sgn * order_cnt_all)  AS order_cnt_all
            ,SUM(sgn * first_sub_gmv_usd_d0) AS first_sub_gmv_usd_d0, SUM(sgn * first_sub_gmv_usd_d14) AS first_sub_gmv_usd_d14
            ,SUM(sgn * first_sub_gmv_usd_all) AS first_sub_gmv_usd_all
            ,SUM(sgn * first_api_gmv_usd_d0) AS first_api_gmv_usd_d0, SUM(sgn * first_api_gmv_usd_d14) AS first_api_gmv_usd_d14
            ,SUM(sgn * first_api_gmv_usd_all) AS first_api_gmv_usd_all
            ,SUM(sgn * first_purchase_order_cnt_d0)  AS first_purchase_order_cnt_d0
            ,SUM(sgn * first_purchase_order_cnt_d14) AS first_purchase_order_cnt_d14
            ,SUM(sgn * first_purchase_order_cnt_all) AS first_purchase_order_cnt_all
            ,SUM(IF(first_purchase_order_cnt_d0  > 0, sgn, 0)) AS first_purchase_user_cnt_d0
            ,SUM(IF(first_purchase_order_cnt_d14 > 0, sgn, 0)) AS first_purchase_user_cnt_d14
            ,SUM(IF(first_purchase_order_cnt_all > 0, sgn, 0)) AS first_purchase_user_cnt_all
            ,SUM(IF(first_purchase_order_cnt_d30  > 0, sgn, 0)) AS first_purchase_user_cnt_d30    -- 2026-11-18 加
            ,SUM(IF(first_purchase_order_cnt_d60  > 0, sgn, 0)) AS first_purchase_user_cnt_d60
            ,SUM(IF(first_purchase_order_cnt_d90  > 0, sgn, 0)) AS first_purchase_user_cnt_d90
            ,SUM(IF(first_purchase_order_cnt_d180 > 0, sgn, 0)) AS first_purchase_user_cnt_d180
            ,SUM(IF(first_purchase_order_cnt_d360 > 0, sgn, 0)) AS first_purchase_user_cnt_d360
    FROM    usr_rows
    GROUP BY d, e, channel, p, country, language, dv
)
-- 安装：凌晨 = 匹配底表全部；白天 = 近两天重挑的 + 全部更早投放日的匹配底表（安装 DWD 白天不变）
,inst_agg AS
(
    SELECT  d, e, channel, p, country, language, '不适用' AS dv, COUNT(1) AS install_cnt   -- 安装只有 App，设备不适用
    FROM    (
                SELECT  m.p_date AS d, m.source_end AS e, m.channel, m.ad_platform AS p, m.country, m.language
                FROM    dws_pollo_ad_delivery_match_dip m
                WHERE   m.p_date >= '20250101' AND m.entity_kind = 2
                AND     ('${run_hour}' < '07' OR m.p_date < TO_CHAR(DATEADD(TO_DATE('${p_date}','yyyymmdd'),-1,'dd'),'yyyymmdd'))
                UNION ALL
                SELECT  d, e, channel, p, country, language
                FROM    ent_pick
                WHERE   kind = 'I'
            ) t
    GROUP BY d, e, channel, p, country, language
)
-- 2025 年 App：Adjust 汇总按挑中的行求和（设备不适用）
,adj_agg AS
(
    SELECT  k.d, k.e, k.channel, k.p, k.country, k.language, '不适用' AS dv
            ,SUM(a.installs) AS install_cnt, SUM(a.reg_d0) AS reg_d0, SUM(a.reg_d14) AS reg_d14, SUM(a.reg_d30) AS reg_d30
    FROM    ent_pick k
    JOIN    adj a ON a.id = k.id
    WHERE   k.kind = 'A'
    GROUP BY k.d, k.e, k.channel, k.p, k.country, k.language
)
-- 花费：凌晨、白天都是全部投放日的当前值
,cost_agg AS
(
    SELECT  d, e, channel, p, country, language, dv
            ,SUM(impressions) AS impressions, SUM(clicks) AS clicks, SUM(cost_usd) AS cost_usd
    FROM    cost_base
    GROUP BY d, e, channel, p, country, language, dv
)
-- 键：有花费、有人（人数净值 > 0）、有安装的任一种（白天某个键的人全被挪走、又没有花费和安装，这一行就不再有）
,keys AS
(
    SELECT d, e, channel, p, country, language, dv FROM cost_agg
    UNION
    SELECT d, e, channel, p, country, language, dv FROM usr_agg WHERE reg_user_cnt_all <> 0
    UNION
    SELECT d, e, channel, p, country, language, dv FROM inst_agg
    UNION
    SELECT d, e, channel, p, country, language, dv FROM adj_agg
)

SELECT  TO_DATE(k.d,'yyyymmdd')                                                             AS stat_date
        ,CURRENT_TIMESTAMP()                                                                AS etl_time
        ,k.e                                                                                AS source_end
        ,k.channel
        ,k.p                                                                                AS ad_platform
        ,k.country
        ,k.language
        ,c.impressions
        ,c.clicks
        ,CAST(c.cost_usd AS DECIMAL(18,4))                                                  AS cost_usd
        ,CAST(IF(k.app_na = 1, NULL, NVL(u.first_sub_gmv_usd_d0, 0) + NVL(u.first_api_gmv_usd_d0, 0)) AS DECIMAL(18,6)) AS first_purchase_gmv_usd_d0
        ,CAST(IF(k.app_na = 1, NULL, NVL(u.first_sub_gmv_usd_d14, 0) + NVL(u.first_api_gmv_usd_d14, 0)) AS DECIMAL(18,6)) AS first_purchase_gmv_usd_d14
        ,CAST(IF(k.app_na = 1, NULL, NVL(u.first_sub_gmv_usd_all, 0) + NVL(u.first_api_gmv_usd_all, 0)) AS DECIMAL(18,6)) AS first_purchase_gmv_usd_all
        ,IF(k.app_na = 1, CAST(NULL AS BIGINT), NVL(u.first_purchase_user_cnt_d0, 0L)) AS first_purchase_user_cnt_d0
        ,IF(k.app_na = 1, CAST(NULL AS BIGINT), NVL(u.first_purchase_user_cnt_d14, 0L)) AS first_purchase_user_cnt_d14
        ,IF(k.app_na = 1, CAST(NULL AS BIGINT), NVL(u.first_purchase_user_cnt_all, 0L)) AS first_purchase_user_cnt_all
        ,IF(k.app_na = 1, CAST(NULL AS BIGINT), NVL(u.first_purchase_order_cnt_d0, 0L)) AS first_purchase_order_cnt_d0
        ,IF(k.app_na = 1, CAST(NULL AS BIGINT), NVL(u.first_purchase_order_cnt_d14, 0L)) AS first_purchase_order_cnt_d14
        ,IF(k.app_na = 1, CAST(NULL AS BIGINT), NVL(u.first_purchase_order_cnt_all, 0L)) AS first_purchase_order_cnt_all
        ,CAST(IF(k.app_na = 1, NULL, NVL(u.first_sub_gmv_usd_d0, 0)) AS DECIMAL(18,6)) AS first_sub_gmv_usd_d0
        ,CAST(IF(k.app_na = 1, NULL, NVL(u.first_sub_gmv_usd_d14, 0)) AS DECIMAL(18,6)) AS first_sub_gmv_usd_d14
        ,CAST(IF(k.app_na = 1, NULL, NVL(u.first_sub_gmv_usd_all, 0)) AS DECIMAL(18,6)) AS first_sub_gmv_usd_all
        ,CAST(IF(k.app_na = 1, NULL, NVL(u.first_api_gmv_usd_d0, 0)) AS DECIMAL(18,6)) AS first_api_gmv_usd_d0
        ,CAST(IF(k.app_na = 1, NULL, NVL(u.first_api_gmv_usd_d14, 0)) AS DECIMAL(18,6)) AS first_api_gmv_usd_d14
        ,CAST(IF(k.app_na = 1, NULL, NVL(u.first_api_gmv_usd_all, 0)) AS DECIMAL(18,6)) AS first_api_gmv_usd_all
        ,IF(k.app_na = 1, IF(k.app_reg_na = 1, CAST(NULL AS BIGINT), NVL(ad.reg_d0, 0L)), NVL(u.reg_user_cnt_d0, 0L)) AS reg_user_cnt_d0
        ,IF(k.app_na = 1, IF(k.app_reg_na = 1, CAST(NULL AS BIGINT), NVL(ad.reg_d14, 0L)), NVL(u.reg_user_cnt_d14, 0L)) AS reg_user_cnt_d14
        ,IF(k.app_na = 1, IF(k.app_reg_na = 1, CAST(NULL AS BIGINT), NVL(ad.reg_d30, 0L)), NVL(u.reg_user_cnt_d30, 0L)) AS reg_user_cnt_d30
        ,IF(k.app_na = 1, CAST(NULL AS BIGINT), NVL(u.reg_user_cnt_d60, 0L)) AS reg_user_cnt_d60
        ,IF(k.app_na = 1, CAST(NULL AS BIGINT), NVL(u.reg_user_cnt_d90, 0L)) AS reg_user_cnt_d90
        ,IF(k.app_na = 1, CAST(NULL AS BIGINT), NVL(u.reg_user_cnt_d180, 0L)) AS reg_user_cnt_d180
        ,IF(k.app_na = 1, CAST(NULL AS BIGINT), NVL(u.reg_user_cnt_d360, 0L)) AS reg_user_cnt_d360
        ,IF(k.app_na = 1, CAST(NULL AS BIGINT), NVL(u.reg_user_cnt_all, 0L)) AS reg_user_cnt_all
        ,CAST(IF(k.app_na = 1, NULL, NVL(u.gmv_usd_d0, 0)) AS DECIMAL(18,6)) AS gmv_usd_d0
        ,CAST(IF(k.app_na = 1, NULL, NVL(u.gmv_usd_d14, 0)) AS DECIMAL(18,6)) AS gmv_usd_d14
        ,CAST(IF(k.app_na = 1, NULL, NVL(u.gmv_usd_d30, 0)) AS DECIMAL(18,6)) AS gmv_usd_d30
        ,CAST(IF(k.app_na = 1, NULL, NVL(u.gmv_usd_d60, 0)) AS DECIMAL(18,6)) AS gmv_usd_d60
        ,CAST(IF(k.app_na = 1, NULL, NVL(u.gmv_usd_d90, 0)) AS DECIMAL(18,6)) AS gmv_usd_d90
        ,CAST(IF(k.app_na = 1, NULL, NVL(u.gmv_usd_d180, 0)) AS DECIMAL(18,6)) AS gmv_usd_d180
        ,CAST(IF(k.app_na = 1, NULL, NVL(u.gmv_usd_d360, 0)) AS DECIMAL(18,6)) AS gmv_usd_d360
        ,CAST(IF(k.app_na = 1, NULL, NVL(u.gmv_usd_all, 0)) AS DECIMAL(18,6)) AS gmv_usd_all
        ,IF(k.app_na = 1, CAST(NULL AS BIGINT), NVL(u.order_cnt_d0, 0L)) AS order_cnt_d0
        ,IF(k.app_na = 1, CAST(NULL AS BIGINT), NVL(u.order_cnt_d14, 0L)) AS order_cnt_d14
        ,IF(k.app_na = 1, CAST(NULL AS BIGINT), NVL(u.order_cnt_d30, 0L)) AS order_cnt_d30
        ,IF(k.app_na = 1, CAST(NULL AS BIGINT), NVL(u.order_cnt_d60, 0L)) AS order_cnt_d60
        ,IF(k.app_na = 1, CAST(NULL AS BIGINT), NVL(u.order_cnt_d90, 0L)) AS order_cnt_d90
        ,IF(k.app_na = 1, CAST(NULL AS BIGINT), NVL(u.order_cnt_d180, 0L)) AS order_cnt_d180
        ,IF(k.app_na = 1, CAST(NULL AS BIGINT), NVL(u.order_cnt_d360, 0L)) AS order_cnt_d360
        ,IF(k.app_na = 1, CAST(NULL AS BIGINT), NVL(u.order_cnt_all, 0L)) AS order_cnt_all
        -- 安装 DWD 从 20260101 起才有数：更早的 App 行取 Adjust 汇总（adj_agg）；Web 不适用为 NULL
        ,CASE WHEN k.app_na = 1 THEN IF(k.app_inst_na = 1, CAST(NULL AS BIGINT), NVL(ad.install_cnt, 0L))
              WHEN k.e = 'APP'  THEN NVL(i.install_cnt, 0L)
              ELSE CAST(NULL AS BIGINT) END                                                AS install_cnt
        ,k.dv                                                                               AS device_type   -- 2026-11-18 追加在末尾
        ,IF(k.app_na = 1, CAST(NULL AS BIGINT), NVL(u.first_purchase_user_cnt_d30, 0L))  AS first_purchase_user_cnt_d30    -- 2026-11-18 追加在末尾
        ,IF(k.app_na = 1, CAST(NULL AS BIGINT), NVL(u.first_purchase_user_cnt_d60, 0L))  AS first_purchase_user_cnt_d60
        ,IF(k.app_na = 1, CAST(NULL AS BIGINT), NVL(u.first_purchase_user_cnt_d90, 0L))  AS first_purchase_user_cnt_d90
        ,IF(k.app_na = 1, CAST(NULL AS BIGINT), NVL(u.first_purchase_user_cnt_d180, 0L)) AS first_purchase_user_cnt_d180
        ,IF(k.app_na = 1, CAST(NULL AS BIGINT), NVL(u.first_purchase_user_cnt_d360, 0L)) AS first_purchase_user_cnt_d360
        ,k.d                                                                                AS p_date
-- 2025 年（20260101 之前）App 行（app_na）：用户侧逐人归因拿不到（安装 DWD 与 Adjust 映射都从 2026 年起），收益 / 订单 / 首购 /
--   注册 D60 及以上输出 NULL（拿不到，不是 0；用户 2026-10-21 定 App 2025 有多少要多少、拿不到的空着）；安装与注册 D0 / D14 / D30
--   取 Adjust 汇总（adj_agg），其中注册在 20250513 前 Adjust 注册事件缺失（app_reg_na），Google 在 20250621~20251110 Adjust 没有
--   归因（花费经 Ad Spend 接入，安装几乎都没算给 Google；app_inst_na），这些也输出 NULL（用户 2026-10-21 定）
FROM    (SELECT d, e, channel, p, country, language, dv, IF(e = 'APP' AND d < '20260101', 1, 0) AS app_na
                ,IF(e = 'APP' AND p = 'google' AND d BETWEEN '20250621' AND '20251110', 1, 0) AS app_inst_na
                ,IF(e = 'APP' AND (d < '20250513' OR (p = 'google' AND d BETWEEN '20250621' AND '20251110')), 1, 0) AS app_reg_na
        FROM    keys) k
LEFT JOIN cost_agg c ON c.d = k.d AND c.e = k.e AND c.channel = k.channel AND c.p = k.p AND c.country = k.country AND c.language = k.language AND c.dv = k.dv
LEFT JOIN usr_agg u  ON u.d = k.d AND u.e = k.e AND u.channel = k.channel AND u.p = k.p AND u.country = k.country AND u.language = k.language AND u.dv = k.dv
LEFT JOIN inst_agg i ON i.d = k.d AND i.e = k.e AND i.channel = k.channel AND i.p = k.p AND i.country = k.country AND i.language = k.language AND i.dv = k.dv
LEFT JOIN adj_agg ad ON ad.d = k.d AND ad.e = k.e AND ad.channel = k.channel AND ad.p = k.p AND ad.country = k.country AND ad.language = k.language AND ad.dv = k.dv
;
