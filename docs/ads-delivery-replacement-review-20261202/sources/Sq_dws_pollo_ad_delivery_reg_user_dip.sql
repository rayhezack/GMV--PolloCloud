--@exclude_input=bigdata_dws.dwd_video_pollo_payment_records_sub_dfp
--@exclude_input=bigdata_dws.Imp_ods_video_pollo_adjust_user_info_df
--@exclude_input=bigdata_dws.Py_dim_pollo_common_global_exchange_rate_dip
--@exclude_input=bigdata_dws.Sq_dim_pollo_marketing_ad_channel_mapping_df
--@exclude_input=bigdata_dws.Sq_dwd_pollo_marketing_adjust_attribution_event_dip
--@exclude_input=bigdata_dws.Sq_dwd_pollo_behavior_base_ad_attribution_dip
--@exclude_input=bigdata_dws.Sq_dwd_pollo_behavior_base_page_view_dip
-- ====================================================================================================
-- dws_pollo_ad_delivery_reg_user_dip  投放注册用户表（投放日口径，一行一个投放带来的注册用户）
-- 版本 v0.4（2026-11-20 规则 11 收窄：安装是 App 付费投放的 App 注册用户不再按网址归 WEB；Web 规则支持 utm_source_op=any（只看 medium，PR / HQ）；
--            同日规则维加 26 条（产品确认版 r53~r63，含 web to app → App · Meta），受影响的人由一次性脚本改写，见【运维】上线）
--      v0.3（2026-11-18 末尾再加首购订单数 D30 / D60 / D90 / D180 / D360，供订阅CAC / 订阅LTV；凌晨全量重算全部人的收益，上线当晚即补齐历史）
--      v0.2（2026-11-18 末尾加设备 device_type，见第二部分「设备」段；v0.1 2026-10-19 开发，10-20 发布，生产 task 10000443263）  本文件 = 表结构 + 口径说明 + ETL 加工；DataWorks 节点同名
-- 姊妹表: 同目录 Sq_dws_pollo_ad_cost_daily_dip.sql（花费 DWS，主表）；两表在投放日 ADS（ads_pollo_ad_attribution_delivery_daily_hip）里按关键字段匹配
-- 与注册日口径的 dws_pollo_ad_attribution_user_dip 并行、互不影响（后者供注册日报表与 ads_pollo_ad_business_daily_dip，不动）
-- ====================================================================================================
--
-- 【定位】
--   回答「投放带来了多少注册用户、带来多少收益」。只存用户侧事实；国家、语言、类别、账户等最终维度在 ADS 里
--   按关键字段与花费 DWS 匹配后从花费侧取（用户 2026-10-19 定：维度都取广告投放侧，花费表是主表）。
--
-- 【粒度与唯一键】
--   一行 = 一个投放带来的注册用户；唯一键 = uid。按注册日分区（p_date = 注册日，不是投放日；ADS 按 delivery_date 加总）。
--   范围（用户 2026-10-19 定「只放投放带来的注册用户」）：email 非空的注册账号，注册日 >= 20250101（2026-10-21 用户定补 2025 年）；
--     Web 限投放同学名单 8 个平台（google / bing / yahoo / naver / meta / x / reddit / linkedin），App 限付费 network；
--     不含自然量、Yandex、达人帖（YouTube / X 达人自己发帖带来的用户）。
--     App 只认不晚于注册的首次安装（用户 2026-10-20 定）：安装日晚于注册日的不算投放带来的注册（多为注册后才第一次在 App 登录，
--     或这台设备在安装 DWD 里的首个安装晚于注册）；Web 注册的人安装须不晚于注册时刻，App 注册的人按天比（Adjust 回传会滞后几分钟）。
--     不算的人退到首访网址归因，网址也不是投放就不进表。注册日口径的原用户表仍把这些人算 App 投放。
--
-- 【口径】
--   注册端     reg_source 为 ios/android，或最早一条 Adjust 映射与注册时刻相差不超过 60 秒的记 App 注册（App 注册的账号第一次在网页用
--              第三方登录时业务会把 reg_source 改成 web）；其余记 Web 注册。App 注册先看安装、Web 注册先看网址（优先级照搬原用户表）。
--              例外（投放组 Lydia 2026-10-23 定：只要首访网址是广告都算 Web 投放，与 App 重合也算 Web，用户本来会多渠道交叉触达）：
--              App 注册的人首访网址是 Web 投放（付费规则、8 个平台、非达人帖）的，按网址归 WEB。
--              2026-11-20 收窄（Lydia、Jens 同意「两边都是付费广告时按注册端定」）：安装来自 App 付费投放（付费且非达人）的不走例外、
--              归 APP；例外只留给安装是非付费渠道或没有安装的人。依据：2026-06 起注册、两边都付费的 App 注册用户里，广告落地埋点
--              找得到首访那次落地的约一半，其中 95% 是先装 App、之后才点的 Web 广告。
--              App 注册账号的首访网址是之后在网页登录时才从首访 cookie 写入的，点广告多在注册之后（2026-01~10：非付费安装约 1 万人
--              由出表改记 WEB；付费安装约 9,700 人由 APP 改记 WEB，其中约 60% 能确认是先装 App 注册、之后才点的 Web 广告）；
--              投放日照 Web 规则回连注册前的匿名账号，回连不上用注册日（delivery_basis=2）。
--   adid 归属  每人用自己映射行的 adid：一台设备上、安装之后注册的每个账号都算（原用户表是每个 adid 只给最新一条映射的用户）。
--   投放日     App = Adjust 首次安装日；Web = 首访日：注册账号按 device_id 前缀回连 email 为空的匿名账号，且两边 first_visit_url 一致，
--              取匿名账号创建时间；回连不上的 Web 用户用注册日（delivery_basis 标出）。北京时间。
--              投放日早于 20250101 的人（2024 年建的匿名账号回连上的 Web 用户，约 1,300 人）所在投放日 cohort 不完整（只含 2025 年起
--              注册的人），按投放日汇总须限 delivery_date >= 20250101。
--   关键字段   source_end / ad_platform / campaign_id / adgroup_id：与花费 DWS 同名同义，ADS 按「投放日 + 这 4 列」匹配，
--              广告组对不上退到 campaign 级。端按归因来源记：Web 注册但归因来自 App 广告的记 APP，App 注册但按首访网址归因的记 WEB。
--   挑行依据   reg_country / visit_language：花费侧一个投放对象一天拆成多行（国家 × 语言）时，用它们挑一行，最终显示值以花费侧为准。
--              visit_language 与花费侧着陆页语言同一规则（路径首段在 19 个语言码内取它，tw→zh-TW，无前缀记 en，登录页取内层网址）。
--   收益       窗口从投放日起算：_dN = 支付日 - 投放日 在 [0, N] 天，_all = 至今累计。毛支付，不扣退款与争议（与注册日报表一致）。
--              首次普通订阅只取第一笔订阅新购（不含升级 / 续费），首次 API credits 单独算；首购 GMV、首购付费用户在 ADS 里由这几列算。
--
-- 【更新方式】（用户 2026-10-19 定：一个节点小时调度，按传入的时间参数走不同算法）
--   参数 p_date=$[yyyymmdd]（定时那天）、run_hour=$[hh24]（定时那一小时，必须两位数，护栏校验）。
--   凌晨那次（run_hour < 07）：全量校准，覆盖写全部分区——全部人的收益重算；昨天、今天注册的人整体重算；
--     更早注册、表里已有的人投放与匹配字段沿用原值（一经算出不再变，用户 2026-10-20 确认）；更早注册、表里还没有的人只补三类：
--     注册日 >= p_date-3（窗口外再留两天，防漏跑）、Adjust 映射行 p_date-3 起才建的 App 用户（映射晚到）、
--     所在注册日分区表里还没有的（首灌 / 清表重建）。更早的老用户因首访网址或注册端事后被改写而变成投放用户的，不补，否则老 cohort
--     的人数天天涨（无密码账号再走邮箱注册会覆盖 firstVisitUrl；App 注册的账号第一次在网页用 Google / Facebook / Kakao 登录，
--     会把 regSource 改成 web 并写入 firstVisitUrl）。时刻排在 Adjust adid→user_id 映射（每天 03:05 同步）之后。
--   白天各次（07~22 点）：增量——注册日 p_date-1、p_date 两个分区按外部表当前状态整体重算（Web + App）；更早注册、最近有支付变化的人
--     （07 点回看到当天 00:00，接住凌晨全量之后的变化；其余整点回看 2 小时）所在的注册日分区：分区内各行投放 / 匹配字段原样带过，
--     收益整体重算。注册日 p_date-1 的人到次日凌晨全量时冻结，冻结的是注册后约 22~46 小时那次算出的值；这期间约 0.7%~0.8% 的
--     Web 投放用户因设备号被后来的登录改写，delivery_basis 由 1 变 2（投放日多数不变）。
--   当天数据取 MaxCompute 外部表直读 Hologres 实时表
--     （ods_external_video_pollo_user_rt / ods_external_video_pollo_payment_records_sub_rt，读法见其建表文件头注释）。
--
-- 【运维】（2026-10-20 代码审查建议，随发布落实）
--   调度  cron 04:05 + 07:05~22:05（凌晨那次 run_hour=04 走全量）。同周期上游只挂工作空间根节点；读到的日表（规则维、汇率、
--         Adjust 映射、安装 DWD、支付 DWD）首行 --@exclude_input 不挂依赖：Adjust 映射、安装 DWD 晚到不超过约 2 天的，由之后的
--         凌晨全量补（超过 2 天见【重跑】）；汇率缺分区或缺币种时，护栏让本节点每小时失败，须当天补汇率；支付 DWD 只作护栏基准，取最新有数分区。
--         配「依赖上一周期：本节点」（用户 2026-10-20 确认，dataworks.py deps --self-dependency）：节点自读本表再整分区覆盖写，
--         实例交错会用旧数据盖掉新数据。代价：实例严格串行且跨天（04:05 等前一天 22:05）；某个实例失败、自动重跑 2 次仍失败后，
--         之后的整点都排队「未运行」、本身不告警（项目级失败告警只在重跑耗尽时报，白天有免打扰），处理见【重跑】。
--   重跑  只需处理第一个失败的实例：当天修好后重跑，跨天的置成功。重跑成功或置成功后，排队的整点按周期顺序自动补跑
--         （各用自己的 p_date / run_hour，含凌晨全量），每个约 4 分钟。排队中的实例不能单独处理，也不要用「强制重跑」（会绕开串行）。
--         禁止整日补数、补历史日期、勾选「重跑下游」：冻结边界按 p_date 参数算，会把已冻结的两个注册日分区按当前状态重算；
--         补数据与手工实例不在串行链上，要避开整点运行时段（如 22:10 之后到次日 04:00 之前）。验收只跑单个实例。
--         07 点那次失败必须当天重跑、不能置成功：08 点起只回看 2 小时，凌晨全量之后到 06:00 的支付变化要等次日全量。
--         凌晨全量被置成功跳过、又停跑 2 天以上时，先删掉停跑前最后一个注册日起的各分区，再手工跑一次全量；
--         否则那几个注册日分区只有停跑前算进去的人，之后注册的、映射晚到的永久缺失。
--         护栏失败（日志里有 GUARD_FAIL）时，先查支付实时表、支付 DWD、汇率维表，修好后当天重跑该实例；跨天的置成功。
--   上线  2026-10-20：开发库按定稿口径算的全量直拷生产作首灌，实例生成 T+1（当天不调度），次日 04:05 起按 cron 运行
--         （以次日周期实例实际生成为准；22:00~24:00 发布的要等到第三天才生成）。
--         以后重建或迁移同理：先灌好全量再开小时调度，否则第一个白天实例写出的表只有两天分区。
--         2026-10-21 补 2025 年：开发库按新代码全量算出 2025 年注册日分区直拷生产（etl_time 是开发库运行时刻），当天发布新代码，
--         匹配底表护栏（用户表最早 etl_time 是今天）当天能过；当晚 04:05 新代码全量重写全部分区（含 2025 年）。拷入之后到当晚之间
--         2025 年注册的人的新支付，白天只回看 2 小时可能接不上，当晚全量补齐。
--         2026-10-23 改端优先级（App 注册、首访网址是 Web 投放的归 WEB）：冻结的老分区不会自己变，当晚由一次性脚本（全量逻辑，
--         改了端的人不受冻结限制、整行按新口径重算）改写这批人，其余行不动；之后日常只按新口径算窗口内新注册的人。
--         2026-11-20 规则 11 收窄 + 规则维加 26 条：同 10-23 做法，一次性脚本只改写受影响的人（规则 11 的 A 组、首装 web to app 的、
--         命中新规则的），整行按新口径重算并在本表与非付费注册用户表之间挪行，其余行不动；没有清表重建（重建会让全部冻结值按当前状态变）。
--   重建  规则维改口径时清表，立刻手工跑一个全量实例（含 2025 年约 7 分钟）按新口径重建，期间暂停投放日 ADS；全量失败表会一直是空的。
--   口径  首灌 / 重建按外部表当前状态算，与上线后日常算出的不可比：
--         ① Web：2026-07-06 前建的匿名账号多数没有首访网址，01~07 月注册的人回连率只有 22%~79%，其余的人投放日用注册日；
--           08 月起首灌比注册当天版本低 1.6~2.7 个点（09 月 93.9% 对 95.9%），上线后冻结值约 95.7%。
--         ② App：注册端（60 秒规则）与 adid 归属（每人用自己的）按当前映射算，与日常口径一致。
--         ③ 2025 年（2026-10-21 补入，算法同首灌）：Web 约 572 万人；2025-03 起匿名账号多数没记首访网址，回连率只有 12%~57%，
--           其余投放日用注册日；1~4 月网址几乎不带 campaign，只能对到平台。App 2025 年注册的人归不到投放（安装 DWD 与 Adjust
--           映射都从 2026 年起，60 秒规则也用不上），表里没有 2025 年的 App 用户；App 注册账号靠首访网址归因的记 WEB。
--
-- ----------------------------------------------------------------------------------------------------
-- DDL（第一列主键、第二列 etl_time）
-- CREATE TABLE IF NOT EXISTS dws_pollo_ad_delivery_reg_user_dip
-- (
--      uid                          STRING        COMMENT '注册用户ID(主键)=业务用户表id;只含投放带来的注册账号(email非空),注册日>=20250101;含已注销账号'
--     ,etl_time                     TIMESTAMP     COMMENT 'ETL写入时间'
--   -- ===== 时间 =====
--     ,register_time                TIMESTAMP     COMMENT '注册时间(北京时间)'
--     ,delivery_date                DATE          COMMENT '投放日(北京时间):App=Adjust首次安装日(只认不晚于注册日的安装);Web=首访日(按device_id前缀回连匿名账号且first_visit_url一致,取匿名账号创建日);回连不上的Web用户用注册日;早于20250101的投放日cohort不完整(只含2025年起注册的人),按投放日汇总须限delivery_date>=20250101;2025年Web多数回连不上首访,投放日用注册日'
--     ,delivery_time                TIMESTAMP     COMMENT '投放时刻:App=首次安装时间(App注册的按天比,同一天内可能晚于注册时刻;Web注册的不晚于注册时刻),Web=匿名账号创建时间,回连不上为注册时间'
--     ,delivery_basis               INT           COMMENT '1-Web首访(匿名账号回连)|2-Web回连不上用注册日|3-App安装日'
--     ,reg_lag_days                 INT           COMMENT '注册日-投放日的天数(>=0);ADS的注册用户_dN=reg_lag_days<=N的人数'
--   -- ===== 与花费DWS匹配的关键字段 =====
--     ,source_end                   STRING        COMMENT '端:APP|WEB,按归因来源记:Web注册但归因来自App广告的记APP,App注册但按首访网址归因的记WEB'
--     ,ad_platform                  STRING        COMMENT '广告平台码(与花费表同一套)'
--     ,campaign_id                  STRING        COMMENT '广告系列ID:Web取自首访网址跟踪参数,App取自Adjust名称末尾括号;取不到为NULL'
--     ,adgroup_id                   STRING        COMMENT '广告组ID:Web取自首访网址跟踪参数,App取自Adjust名称末尾括号;取不到为NULL'
--   -- ===== 挑行依据(最终显示值以花费侧为准) =====
--     ,reg_country                  STRING        COMMENT '注册国家ISO2(用户侧原值),非2位码为NULL'
--     ,visit_language               STRING        COMMENT '首访语言(与花费侧着陆页语言同一规则):en|ja|ko|es|de|fr|it|pt|ar|nl|id|tr|ru|zh|zh-TW|th|pl|da|nb|未知;App为不适用'
--   -- ===== 归因溯源 =====
--     ,attribution_source           INT           COMMENT '1-Web首访网址|2-App Adjust首次安装'
--     ,rule_id                      STRING        COMMENT '命中的规则维rule_id'
--   -- ===== 收益(窗口从投放日起算,_dN=支付日-投放日在[0,N]天,_all=至今累计;金额USD) =====
--     ,gmv_usd_d0                   DECIMAL(18,6) COMMENT 'D0 GMV'
--     ,gmv_usd_d14                  DECIMAL(18,6) COMMENT 'D14 GMV'
--     ,gmv_usd_d30                  DECIMAL(18,6) COMMENT 'D30 GMV'
--     ,gmv_usd_d60                  DECIMAL(18,6) COMMENT 'D60 GMV'
--     ,gmv_usd_d90                  DECIMAL(18,6) COMMENT 'D90 GMV'
--     ,gmv_usd_d180                 DECIMAL(18,6) COMMENT 'D180 GMV'
--     ,gmv_usd_d360                 DECIMAL(18,6) COMMENT 'D360 GMV'
--     ,gmv_usd_all                  DECIMAL(18,6) COMMENT '总 GMV(投放日至今累计)'
--     ,order_cnt_d0                 BIGINT        COMMENT 'D0 订单数'
--     ,order_cnt_d14                BIGINT        COMMENT 'D14 订单数'
--     ,order_cnt_d30                BIGINT        COMMENT 'D30 订单数'
--     ,order_cnt_d60                BIGINT        COMMENT 'D60 订单数'
--     ,order_cnt_d90                BIGINT        COMMENT 'D90 订单数'
--     ,order_cnt_d180               BIGINT        COMMENT 'D180 订单数'
--     ,order_cnt_d360               BIGINT        COMMENT 'D360 订单数'
--     ,order_cnt_all                BIGINT        COMMENT '总 订单数(投放日至今累计)'
--     ,first_sub_gmv_usd_d0         DECIMAL(18,6) COMMENT 'D0 首次普通订阅GMV:只取第一笔订阅新购,不含升级/续费'
--     ,first_sub_gmv_usd_d14        DECIMAL(18,6) COMMENT 'D14 首次普通订阅GMV'
--     ,first_sub_gmv_usd_all        DECIMAL(18,6) COMMENT '总 首次普通订阅GMV'
--     ,first_api_gmv_usd_d0         DECIMAL(18,6) COMMENT 'D0 首次API credits GMV'
--     ,first_api_gmv_usd_d14        DECIMAL(18,6) COMMENT 'D14 首次API credits GMV'
--     ,first_api_gmv_usd_all        DECIMAL(18,6) COMMENT '总 首次API credits GMV'
--     ,first_purchase_order_cnt_d0  BIGINT        COMMENT 'D0 首购订单数=首次普通订阅订单+首次API credits订单;一人最多2单'
--     ,first_purchase_order_cnt_d14 BIGINT        COMMENT 'D14 首购订单数'
--     ,first_purchase_order_cnt_all BIGINT        COMMENT '总 首购订单数'
--   -- ===== 2026-11-18 追加(ALTER TABLE ADD COLUMNS,在末尾) =====
--     ,device_type                  STRING        COMMENT '设备:电脑|手机|平板|未知|不适用(App归因);Web优先取首访网址里广告平台的设备参数device=(c电脑/m手机/t平板,2025-09起约96%有),没有的按注册账号设备号前缀回连广告落地埋点最早一条的设备类型,再没有的用页面浏览Web最早一条的操作系统(iPad报Mac,记电脑);2025-09前基本为未知;与投放字段一样注册后约两天冻结'
--     ,first_purchase_order_cnt_d30  BIGINT       COMMENT 'D30 首购订单数=首次普通订阅订单+首次API credits订单(支付日-投放日在[0,30]天);一人最多2单;>0即D30首购付费用户(2026-11-18加,订阅CAC/LTV用)'
--     ,first_purchase_order_cnt_d60  BIGINT       COMMENT 'D60 首购订单数(同上,[0,60]天)'
--     ,first_purchase_order_cnt_d90  BIGINT       COMMENT 'D90 首购订单数(同上,[0,90]天)'
--     ,first_purchase_order_cnt_d180 BIGINT       COMMENT 'D180 首购订单数(同上,[0,180]天)'
--     ,first_purchase_order_cnt_d360 BIGINT       COMMENT 'D360 首购订单数(同上,[0,360]天)'
-- )
-- COMMENT '投放注册用户表:一行=一个投放带来的注册用户(email非空,注册日>=20250101;Web限投放同学名单8个平台,App限付费network且首次安装不晚于注册日,不含自然量/Yandex/达人帖);按注册日分区;投放日=App首次安装日/Web首访日(回连不上用注册日),按投放日汇总须限delivery_date>=20250101;2025年没有App用户(归不到投放);只存用户侧事实,国家/语言/类别/账户在投放日ADS里按投放日+端+平台+campaign+adgroup与dws_pollo_ad_cost_daily_dip匹配后从花费侧取;收益窗口从投放日起算;小时调度,凌晨全量校准、白天增量;问数按注册日或delivery_date区间过滤后SUM,非快照表'
-- PARTITIONED BY (p_date STRING COMMENT '注册日 yyyymmdd(不是投放日);凌晨全量覆盖写全部分区,白天只覆盖写受影响的分区')
-- ;
-- ----------------------------------------------------------------------------------------------------
-- ----------------------------------------------------------------------------------------------------
-- 第二部分 ETL 加工
-- 参数  : p_date=$[yyyymmdd]（定时那天）  run_hour=$[hh24]（定时那一小时）
-- 模式  : run_hour < 07  全量：覆盖写全部分区——昨天、今天注册的人整体重算；更早注册、表里已有的人投放与匹配字段沿用原值、收益重算；
--                              更早注册、表里还没有的人只补三类（见头注释【更新方式】）。表为空时即完整初始化
--         run_hour >= 07 增量：① 注册日 p_date-1、p_date 两个分区按外部表当前状态整体重算（含最近新注册的人）
--                              ② 更早注册、最近有支付变化的人所在的注册日分区：分区内各行的投放 / 匹配字段原样带过，收益整体重算
--         ★注册日早于 p_date-1 的人，投放与匹配字段冻结后不再变（窗口内两天每次重算；注册账号的设备号会被后来的登录改写，
--           全量重算会让历史投放日天天变）；规则维改口径见【运维】
-- 数据源: 用户、支付取外部表（实时、当前状态）；App 取 Adjust 映射（每天 03:05 同步）与安装事件 DWD；规则维、汇率维表
-- 归因  : 照搬 dws_pollo_ad_attribution_user_dip 的规则维匹配（首条命中即止）与端的优先级；与原表不同的是注册端按 60 秒规则纠正、
--         adid 每人用自己的、App 注册且首访网址是 Web 投放的按网址归 WEB（见【口径】注册端）；新表只留投放用户，语言换新规则
-- 投放日: Web = 注册账号设备前缀 + 首访网址与匿名账号一致、匿名账号建于注册之前，取最早的一个；回连不上用注册时间。
--         App = 首次安装时间，只认不晚于注册的（Web 注册的人按时刻比，App 注册的人按天比）
-- 收益  : 按单计算；支付日 = date_created；剔除风控单（filter_reason 非空）与 0 元单；汇率取支付日前两天分区（早于 20260522 取 20260522），
--         缺汇率不兜底、护栏让节点报错；首次普通订阅 / 首次 API 各取全史第一笔（同秒按单号）；窗口 d = 支付日 - 投放日，_dN 取 0<=d<=N，_all 取 d>=0
-- ★外部表读法：下面三个会话参数必须带（直读 Hologres 底层存储；直读不了就报错，不退回 JDBC；谓词下推）
-- ----------------------------------------------------------------------------------------------------
SET odps.sql.hive.compatible = true;
SET odps.table.api.enable.holo.table = true;
SET odps.table.api.allow.fallback.jdbc = false;
SET odps.external.holo.read.table.rules = {predicate_pushdown_mode:on};

-- 护栏：任一条不满足，FAILIF 就让作业失败、节点不再往下执行 INSERT（不依赖 strict 开关，DataStudio 运行与周期调度一致）
--   ① run_hour 是两位小时数（字符串比较 '4' < '07' 为假，会静默走增量）
--   ② 支付外部表正常单数 >= 支付 DWD 最新有数分区（MAX_PT，DWD 晚到就退到上一个）的 99%，且该分区非空
--      （Hologres 实时表重建 / 回灌时读到空表或半表，全量会把全表收益写成 0）
--   ③ 缺汇率 0 单：查的是全部正常单，任一单缺汇率本节点就失败（SUM 会跳过缺汇率的单，GMV 静默少算）
WITH fx AS
(
    SELECT  fx_ymd, cur, exchange_rate
    FROM    (
                SELECT  p_date AS fx_ymd, UPPER(base_currency_code) AS cur, exchange_rate
                        ,ROW_NUMBER() OVER (PARTITION BY p_date, UPPER(base_currency_code) ORDER BY stat_date DESC, etl_time DESC) AS rn
                FROM    mc_prd.dim_pollo_common_global_exchange_rate_dip
                WHERE   p_date >= '20260522' AND quote_currency_code = 'USD'
            ) t
    WHERE   rn = 1
)
,pay AS
(
    SELECT  CAST(s.amount_received AS DECIMAL(38,10)) * f.exchange_rate / 100 AS amount_usd
    FROM    mc_prd.ods_external_video_pollo_payment_records_sub_rt s
    LEFT JOIN fx f
    ON      f.cur = UPPER(s.currency)
    AND     f.fx_ymd = GREATEST(TO_CHAR(DATEADD(s.date_created,-2,'dd'),'yyyymmdd'),'20260522')
    WHERE   s.amount_received > 0
    AND     NULLIF(TRIM(s.user_id),'') IS NOT NULL
    AND     TRIM(COALESCE(s.filter_reason,'')) = ''
)
,dwd AS
(
    SELECT  COUNT(*) AS n_dwd
    FROM    mc_prd.dwd_video_pollo_payment_records_sub_dfp
    WHERE   p_date = MAX_PT('mc_prd.dwd_video_pollo_payment_records_sub_dfp')   -- 最新有数分区；表里没有有数分区时编译报错
    AND     amount_received > 0
    AND     NULLIF(TRIM(user_id),'') IS NOT NULL
    AND     COALESCE(order_risk_tag,'NORMAL_ORDER') = 'NORMAL_ORDER'
)
SELECT  FAILIF(NOT COALESCE(    '${run_hour}' RLIKE '^([01][0-9]|2[0-3])$'
                            AND d.n_dwd > 0
                            AND p.n_pay >= d.n_dwd * 0.99
                            AND p.n_nofx = 0, FALSE)                          -- FAILIF(NULL) 不报错，要包 COALESCE
              ,'GUARD_FAIL: run_hour / payment external table count / missing fx') AS guard_ok
        ,p.n_pay, d.n_dwd, p.n_nofx
FROM    (SELECT COUNT(*) AS n_pay, COUNT(IF(amount_usd IS NULL, 1, NULL)) AS n_nofx FROM pay) p
CROSS JOIN dwd d
;

INSERT OVERWRITE TABLE dws_pollo_ad_delivery_reg_user_dip PARTITION (p_date)
-- ============================ 用户：外部表一次读出注册账号与匿名账号 ============================
WITH ext_usr AS
(
    SELECT  CAST(id AS STRING) AS id, email, device_id, first_visit_url, date_created, reg_source, reg_country
    FROM    mc_prd.ods_external_video_pollo_user_rt
)
-- 每人最早一条 Adjust 映射的建行时间：与注册时刻相差不超过 60 秒视为 App 内注册（见 usr.reg_end）
,map_first AS
(
    SELECT  NULLIF(TRIM(user_id),'') AS map_uid, MIN(created_date) AS map_created
    FROM    mc_prd.ods_video_pollo_adjust_user_info_df
    WHERE   NULLIF(TRIM(user_id),'') IS NOT NULL
    GROUP BY NULLIF(TRIM(user_id),'')
)
-- 本次要重算的注册用户：全量 = 注册日 20250101 起；增量 = 昨天、今天两个注册日（注册 = email 非空）
,usr AS
(
    SELECT  id                                                                      AS uid
            ,date_created                                                           AS register_time
            ,CAST(date_created AS DATE)                                             AS register_date
            -- 注册端：App 注册的账号第一次在网页用第三方登录时业务会把 reg_source 改成 web，最早一条 Adjust 映射与注册时刻
            --   相差不超过 60 秒的仍记 APP（ios/android 账号 96~97% 带这个特征；用户 2026-10-20 定）
            ,CASE WHEN LOWER(reg_source) IN ('ios','android')                              THEN 'APP'
                  WHEN ABS(UNIX_TIMESTAMP(map_created) - UNIX_TIMESTAMP(date_created)) <= 60 THEN 'APP'
                  ELSE 'WEB' END                                                    AS reg_end
            ,IF(reg_country RLIKE '^[A-Z]{2}$', reg_country, CAST(NULL AS STRING))  AS reg_country
            ,NULLIF(TRIM(first_visit_url),'')                                       AS first_visit_url
            ,NULLIF(REGEXP_EXTRACT(device_id,'^([^$_]+)',1),'')                     AS dkey      -- 设备键 = 浏览器 cookie 里的 32 位码
    FROM    ext_usr
    LEFT JOIN map_first ON map_uid = id
    WHERE   NULLIF(TRIM(CAST(email AS STRING)),'') IS NOT NULL
    AND     NULLIF(TRIM(id),'') IS NOT NULL
    AND     TO_CHAR(date_created,'yyyymmdd')
            BETWEEN IF('${run_hour}' < '07', '20250101', TO_CHAR(DATEADD(TO_DATE('${p_date}','yyyymmdd'),-1,'dd'),'yyyymmdd'))
                AND '${p_date}'
)
,rules AS
(
    SELECT  rule_id, source_end, priority, match_type, utm_source_val, utm_source_op, utm_medium_val, utm_medium_op
            ,url_pattern, network_pattern, channel, platform, category, is_paid
    FROM    mc_prd.dim_pollo_marketing_ad_channel_mapping_df
)
-- ============================ Web 归因：首访网址 → 规则维（照搬原用户表）============================
,web_parse AS
(
    SELECT  uid
            ,url_l
            ,LOWER(TRIM(NULLIF(REGEXP_EXTRACT(first_visit_url,'(?i)[?&]utm_source=([^&#]+)',1),''))) AS utm_source_l
            ,LOWER(TRIM(NULLIF(REGEXP_EXTRACT(first_visit_url,'(?i)[?&]utm_medium=([^&#]+)',1),''))) AS utm_medium_l
            -- campaignid 优先，没有再退 gad_campaignid（PMax 两个参数指向不同 campaign，顺序不能换）
            ,COALESCE(NULLIF(REGEXP_EXTRACT(first_visit_url,'(?i)[?&](?:campaignid|campaign_id)=([^&#]+)',1),'')
                     ,NULLIF(REGEXP_EXTRACT(first_visit_url,'(?i)[?&]gad_campaignid=([^&#]+)',1),''))  AS campaign_id
            ,NULLIF(REGEXP_EXTRACT(first_visit_url,'(?i)[?&](?:adgroupid|adgroup_id)=([^&#]+)',1),'')  AS adgroup_id
    FROM    (SELECT uid, first_visit_url, LOWER(first_visit_url) AS url_l FROM usr WHERE first_visit_url IS NOT NULL) t
)
,web_match AS
(
    SELECT  uid, rule_id, channel, platform, is_paid
    FROM    (
                SELECT  /*+ MAPJOIN(r) */
                        p.uid, r.rule_id, r.channel, r.platform, r.is_paid
                        ,ROW_NUMBER() OVER (PARTITION BY p.uid ORDER BY r.priority, r.rule_id) AS rn
                FROM    web_parse p
                JOIN    rules r
                ON      r.source_end = 'web'
                AND     r.match_type IN ('click_id','ref','utm')
                AND     (
                            (r.match_type IN ('click_id','ref') AND p.url_l RLIKE r.url_pattern)
                         OR (r.match_type = 'utm'
                             AND ((r.utm_source_op = 'eq'   AND p.utm_source_l = r.utm_source_val)
                               OR (r.utm_source_op = 'like' AND INSTR(p.utm_source_l, r.utm_source_val) > 0)
                               OR  r.utm_source_op = 'any')             -- any：不看来源，没有 utm_source 也参与，只按 medium 判（PR / HQ，2026-11-20 加）
                             AND (r.utm_medium_op = 'any'
                               OR (r.utm_medium_op = 'eq'       AND p.utm_medium_l = r.utm_medium_val)
                               OR (r.utm_medium_op = 'like'     AND INSTR(NVL(p.utm_medium_l,''), r.utm_medium_val) > 0)
                               OR (r.utm_medium_op = 'not_like' AND INSTR(NVL(p.utm_medium_l,''), r.utm_medium_val) = 0)))
                        )
            ) t
    WHERE   rn = 1
)
,web_attr AS
(
    SELECT  p.uid
            ,COALESCE(m.rule_id,  IF(p.utm_source_l IS NOT NULL, 'web-fb-01', 'web-fb-02'))   AS rule_id
            ,COALESCE(m.channel,  IF(p.utm_source_l IS NOT NULL, '其他', '自然量'))            AS channel
            ,COALESCE(m.platform, IF(p.utm_source_l IS NOT NULL, CAST(NULL AS STRING), 'SEO')) AS channel_platform
            ,IF(m.is_paid = 'Y', 1L, 0L)                                                      AS is_paid
            ,p.campaign_id, p.adgroup_id
    FROM    web_parse p
    LEFT JOIN web_match m ON p.uid = m.uid
)
-- ============================ App 归因：Adjust 首次安装 → 规则维（照搬原用户表）============================
,inst AS
(
    SELECT  adid, event_time, network, campaign_name, adgroup_name
    FROM    (
                SELECT  mmp_ad_adid AS adid, event_time, mmp_ad_network_name AS network
                        ,mmp_ad_campaign_name AS campaign_name, mmp_ad_adgroup_name AS adgroup_name
                        ,ROW_NUMBER() OVER (PARTITION BY mmp_ad_adid ORDER BY event_time, record_id) AS rn
                FROM    mc_prd.dwd_pollo_marketing_adjust_attribution_event_dip
                WHERE   p_date >= '20250101'
                AND     NULLIF(TRIM(mmp_ad_adid),'') IS NOT NULL
                AND     LOWER(TRIM(mmp_ad_activity_kind)) = 'install'
            ) t
    WHERE   rn = 1
)
-- adid → 用户：每人用自己映射行的 adid（映射一人一行，adid 建行后不改；首灌与日常同一口径，用户 2026-10-20 定）。
--   同一台设备上、安装之后注册的每个账号都算（日常运行本来如此）；原用户表是每个 adid 只给最新一条映射的用户
,adid_uid AS
(
    SELECT  adid, uid
    FROM    (
                SELECT  NULLIF(TRIM(adid),'') AS adid, NULLIF(TRIM(user_id),'') AS uid
                        ,ROW_NUMBER() OVER (PARTITION BY NULLIF(TRIM(user_id),'') ORDER BY created_date, id) AS rn
                FROM    mc_prd.ods_video_pollo_adjust_user_info_df
                WHERE   NULLIF(TRIM(adid),'') IS NOT NULL AND NULLIF(TRIM(user_id),'') IS NOT NULL
            ) t
    WHERE   rn = 1
)
,app_inst AS
(
    SELECT  uid, event_time, network, campaign_name, adgroup_name
    FROM    (
                SELECT  m.uid, i.event_time, i.network, i.campaign_name, i.adgroup_name
                        ,ROW_NUMBER() OVER (PARTITION BY m.uid ORDER BY i.event_time, i.adid) AS rn
                FROM    inst i
                JOIN    adid_uid m ON i.adid = m.adid
                JOIN    usr u      ON m.uid = u.uid
                WHERE   CAST(i.event_time AS DATE) <= u.register_date            -- 安装日晚于注册日的不算
                AND     (u.reg_end = 'APP' OR i.event_time <= u.register_time)   -- Web 注册的人安装须不晚于注册时刻；App 注册的按天比（Adjust 回传滞后几分钟）
            ) t
    WHERE   rn = 1
)
,app_match AS
(
    SELECT  uid, rule_id, channel, platform, is_paid
    FROM    (
                SELECT  /*+ MAPJOIN(r) */
                        a.uid, r.rule_id, r.channel, r.platform, r.is_paid
                        ,ROW_NUMBER() OVER (PARTITION BY a.uid ORDER BY r.priority, r.rule_id) AS rn
                FROM    app_inst a
                JOIN    rules r
                ON      r.source_end = 'app' AND r.match_type = 'network' AND a.network LIKE r.network_pattern
            ) t
    WHERE   rn = 1
)
,app_attr AS
(
    SELECT  a.uid
            ,COALESCE(m.rule_id, 'app-fb-01')                                                 AS rule_id
            ,COALESCE(m.channel, '其他')                                                       AS channel
            ,m.platform                                                                        AS channel_platform
            ,IF(m.is_paid = 'Y', 1L, 0L)                                                       AS is_paid
            ,NULLIF(REGEXP_EXTRACT(a.campaign_name,'\\((\\d+)\\)\\s*$',1),'')                   AS campaign_id
            ,NULLIF(REGEXP_EXTRACT(a.adgroup_name,'\\((\\d+)\\)\\s*$',1),'')                    AS adgroup_id
            ,a.event_time                                                                      AS install_time
    FROM    app_inst a
    LEFT JOIN app_match m ON a.uid = m.uid
)
-- ============================ 合并：端的优先级同原用户表（App 注册先看安装，Web 注册先看网址）============================
-- 例外：App 注册的人首访网址是 Web 投放（付费规则、8 个平台、非达人帖）的，按网址归 WEB——不管点广告在注册前后
--   （投放组 2026-10-23 定，与 App 重合也算 Web）
--   2026-11-20 改（Lydia、Jens 同意「两边都是付费广告时按注册端定」）：安装来自 App 付费投放（付费且非达人）的不再走例外，
--   按 App 注册先看安装归 APP；例外只留给安装是非付费渠道或没有安装的人
,picked AS
(
    SELECT  uid, register_time, register_date, reg_country, first_visit_url, dkey, attribution_source
            ,CASE attribution_source WHEN 1L THEN w_rule_id     WHEN 2L THEN a_rule_id     END AS rule_id
            ,CASE attribution_source WHEN 1L THEN w_channel     WHEN 2L THEN a_channel     END AS channel
            ,CASE attribution_source WHEN 1L THEN w_platform    WHEN 2L THEN a_platform    END AS channel_platform
            ,CASE attribution_source WHEN 1L THEN w_is_paid     WHEN 2L THEN a_is_paid     ELSE 0L END AS is_paid
            ,CASE attribution_source WHEN 1L THEN w_campaign_id WHEN 2L THEN a_campaign_id END AS campaign_id
            ,CASE attribution_source WHEN 1L THEN w_adgroup_id  WHEN 2L THEN a_adgroup_id  END AS adgroup_id
            ,CASE attribution_source WHEN 2L THEN install_time  END                            AS install_time
    FROM    (
                SELECT  u.uid, u.register_time, u.register_date, u.reg_country, u.first_visit_url, u.dkey
                        ,CASE WHEN u.reg_end = 'APP' AND w.is_paid = 1L AND w.channel <> 'KOL'          -- 与 ad_user 的 Web 投放用户条件一致
                                   AND w.channel_platform IN ('谷歌','Youtube','Bing','Yahoo','Naver','Meta','X','Reddit','Linkedin')
                                   AND NOT COALESCE(a.is_paid = 1L AND a.channel <> 'KOL', FALSE) THEN 1L      -- 安装是 App 付费投放的不走例外（2026-11-20）
                              WHEN u.reg_end = 'APP' AND a.uid IS NOT NULL THEN 2L
                              WHEN u.reg_end = 'APP' AND w.uid IS NOT NULL THEN 1L
                              WHEN u.reg_end = 'WEB' AND w.uid IS NOT NULL THEN 1L
                              WHEN u.reg_end = 'WEB' AND a.uid IS NOT NULL THEN 2L
                              ELSE 9L END                                                      AS attribution_source
                        ,w.rule_id AS w_rule_id, w.channel AS w_channel, w.channel_platform AS w_platform, w.is_paid AS w_is_paid
                        ,w.campaign_id AS w_campaign_id, w.adgroup_id AS w_adgroup_id
                        ,a.rule_id AS a_rule_id, a.channel AS a_channel, a.channel_platform AS a_platform, a.is_paid AS a_is_paid
                        ,a.campaign_id AS a_campaign_id, a.adgroup_id AS a_adgroup_id, a.install_time
                FROM    usr u
                LEFT JOIN web_attr w ON u.uid = w.uid
                LEFT JOIN app_attr a ON u.uid = a.uid
            ) t
)
-- 只留投放用户：Web 限投放同学名单 8 个平台且不是达人帖（channel=KOL），App 限付费 network（有平台码）；端按归因来源记
,ad_user AS
(
    SELECT  *
    FROM    (
                SELECT  p.*
                        ,CASE p.attribution_source WHEN 1L THEN 'WEB' WHEN 2L THEN 'APP' END   AS source_end
                        ,CASE WHEN p.is_paid = 1L THEN
                              CASE p.channel_platform
                                   WHEN '谷歌' THEN 'google' WHEN 'Youtube' THEN 'google' WHEN 'Bing' THEN 'bing' WHEN 'Yahoo' THEN 'yahoo'
                                   WHEN 'Yandex' THEN 'yandex' WHEN 'Naver' THEN 'naver' WHEN 'Meta' THEN 'meta' WHEN 'TK' THEN 'tiktok'
                                   WHEN 'Apple' THEN 'asa' WHEN 'Appier' THEN 'appier' WHEN 'MTG' THEN 'mtg' WHEN 'X' THEN 'x'
                                   WHEN 'Reddit' THEN 'reddit' WHEN 'Linkedin' THEN 'linkedin' WHEN 'Snapchat' THEN 'snapchat' WHEN 'Kwai' THEN 'kwai'
                                   ELSE CAST(NULL AS STRING) END
                         END                                                                     AS ad_platform
                FROM    picked p
            ) t
    WHERE   is_paid = 1L
    AND     (   (attribution_source = 1L AND ad_platform IN ('google','bing','yahoo','naver','meta','x','reddit','linkedin') AND channel <> 'KOL')
             OR (attribution_source = 2L AND ad_platform IS NOT NULL) )
)
-- ============================ 首访语言：与花费侧着陆页同一规则；登录页取内层网址，最多两层 ============================
,lang_l1 AS
(
    SELECT  uid, s0
            ,COALESCE(
                 IF(NVL(REGEXP_EXTRACT(REGEXP_REPLACE(REGEXP_REPLACE(LOWER(s0),'[?#].*$',''),'^([a-z][a-z0-9+.-]*:)?//',''),'^[^/]*/([^/]*)',1),'')
                        IN ('sign-in','sign-up','sign-in-google'),
                    NULLIF(URL_DECODE(COALESCE(NULLIF(REGEXP_EXTRACT(s0,'(?i)[?&]redirect=([^&#]*)',1),''),
                                               NULLIF(REGEXP_EXTRACT(s0,'(?i)[?&]originurl=([^&#]*)',1),''),
                                               NULLIF(REGEXP_EXTRACT(s0,'(?i)[?&]callbackurl=([^&#]*)',1),''))),''),
                    CAST(NULL AS STRING)),
                 s0)                                                                                   AS s1
    FROM    (SELECT uid, first_visit_url AS s0 FROM ad_user WHERE attribution_source = 1L) t
)
,lang_l2 AS
(
    SELECT  uid, s0
            ,COALESCE(
                 IF(NVL(REGEXP_EXTRACT(REGEXP_REPLACE(REGEXP_REPLACE(LOWER(s1),'[?#].*$',''),'^([a-z][a-z0-9+.-]*:)?//',''),'^[^/]*/([^/]*)',1),'')
                        IN ('sign-in','sign-up','sign-in-google'),
                    NULLIF(URL_DECODE(COALESCE(NULLIF(REGEXP_EXTRACT(s1,'(?i)[?&]redirect=([^&#]*)',1),''),
                                               NULLIF(REGEXP_EXTRACT(s1,'(?i)[?&]originurl=([^&#]*)',1),''),
                                               NULLIF(REGEXP_EXTRACT(s1,'(?i)[?&]callbackurl=([^&#]*)',1),''))),''),
                    CAST(NULL AS STRING)),
                 s1)                                                                                   AS s2
    FROM    lang_l1
)
,lang AS
(
    SELECT  uid
            ,CASE WHEN s0 IS NULL                                               THEN '未知'
                  WHEN host <> '' AND NOT host RLIKE '^(.+[.])?pollo[.]ai[.]?$' THEN '未知'      -- 非 pollo.ai 系域名
                  WHEN seg1 IN ('tw','zh-tw')                                    THEN 'zh-TW'
                  WHEN seg1 = 'jp'                                               THEN 'ja'
                  WHEN seg1 IN ('en','de','es','fr','it','pt','ja','ko','ar','nl','id','tr','ru','th','zh','pl','da','nb') THEN seg1
                  ELSE 'en'                                                                        -- 无语言前缀 = 英语
             END                                                                                       AS visit_language
    FROM    (
                SELECT  uid, s0
                        ,NVL(REGEXP_EXTRACT(u,'^([^/:]+)',1),'')                                       AS host
                        ,NVL(REGEXP_EXTRACT(u,'^[^/]*/([^/]*)',1),'')                                  AS seg1
                FROM    (
                            SELECT  uid, s0
                                    ,REGEXP_REPLACE(REGEXP_REPLACE(LOWER(TRIM(NVL(s2,''))),'[?#].*$',''),'^([a-z][a-z0-9+.-]*:)?//','') AS u
                            FROM    lang_l2
                        ) t1
            ) t2
)
-- ============================ Web 投放日：注册账号按设备前缀 + 首访网址回连匿名账号 ============================
,fv_anon AS
(
    SELECT  id AS anon_id, date_created AS anon_time
            ,NULLIF(TRIM(first_visit_url),'')                       AS fvu
            ,NULLIF(REGEXP_EXTRACT(device_id,'^([^$_]+)',1),'')     AS dkey
    FROM    ext_usr
    WHERE   id LIKE 'anon-%' AND id NOT LIKE 'anon-ios-%' AND id NOT LIKE 'anon-android-%'   -- Web 匿名账号
    AND     NULLIF(TRIM(CAST(email AS STRING)),'') IS NULL
    AND     NULLIF(TRIM(first_visit_url),'') IS NOT NULL
    AND     NULLIF(REGEXP_EXTRACT(device_id,'^([^$_]+)',1),'') IS NOT NULL
)
-- 匿名账号必须建于注册之前；有多个取最早的（同时刻按匿名 id），即首访
,fv_link AS
(
    SELECT  uid, anon_time
    FROM    (
                SELECT  r.uid, a.anon_time
                        ,ROW_NUMBER() OVER (PARTITION BY r.uid ORDER BY a.anon_time, a.anon_id) AS rn
                FROM    (SELECT uid, dkey, first_visit_url AS fvu, register_time FROM ad_user
                         WHERE attribution_source = 1L AND dkey IS NOT NULL AND first_visit_url IS NOT NULL) r
                JOIN    fv_anon a ON a.dkey = r.dkey AND a.fvu = r.fvu
                WHERE   a.anon_time <= r.register_time
            ) t
    WHERE   rn = 1
)
-- ============================ 设备（2026-11-18 加，投放组 Lydia 要统计看板分 PC / H5）============================
-- Web 依次取：⓪ 首访网址里广告平台带的设备参数 device=（Google / Bing / Yahoo 跟踪模板的 {device}：c 电脑 / m 手机 / t 平板；
--      2025-09 起约 96% 的 Web 投放用户有；与花费按设备拆用的是同一套平台分类，用户表实时，当天注册当天就有；用户 2026-11-18 定优先用它）
--   ① 按注册账号设备键回连广告落地埋点最早一条的 device_type（1 电脑 / 2 手机 / 3 平板；08-01 起才有值；与 ⓪ 一致约 98%）
--   ② 没有落地埋点的，用页面浏览 Web 最早一条的操作系统（iOS / Android / HarmonyOS = 手机，Windows / Mac / Linux 等 = 电脑；
--      iPad 的系统报 Mac，分不出平板）③ 都没有 = 未知。App 归因 = 不适用。
-- 两张行为 DWD 都是天表（T+1）：网址里没带设备参数的人，今天注册的白天多为未知，次日白天按昨天的分区补上，再到第三天凌晨随投放字段一起冻结。
-- 读的分区有界：落地埋点全量那次从 20260801 起（天约 15MB），白天回看 30 天；页面浏览只回看 2 天（天约 250MB），
--   所以清表重建（见【运维】重建）后，冻结的老用户里靠页面浏览补的约 17% 会变成未知，须再跑一次设备回填。
,dev_lp AS
(
    SELECT  dkey, device_type
    FROM    (
                SELECT  NULLIF(REGEXP_EXTRACT(device_id,'^([^$_]+)',1),'')                       AS dkey
                        ,CASE device_type WHEN 1 THEN '电脑' WHEN 2 THEN '手机' WHEN 3 THEN '平板' END AS device_type
                        ,ROW_NUMBER() OVER (PARTITION BY NULLIF(REGEXP_EXTRACT(device_id,'^([^$_]+)',1),'')
                                            ORDER BY event_time, record_id)                      AS rn
                FROM    mc_prd.dwd_pollo_behavior_base_ad_attribution_dip
                WHERE   p_date >= IF('${run_hour}' < '07', '20260801', TO_CHAR(DATEADD(TO_DATE('${p_date}','yyyymmdd'),-30,'dd'),'yyyymmdd'))
                AND     p_date <= '${p_date}'
                AND     platform_type = 'WEB' AND device_type IN (1, 2, 3)
                AND     NULLIF(REGEXP_EXTRACT(device_id,'^([^$_]+)',1),'') IS NOT NULL
            ) t
    WHERE   rn = 1
)
,dev_pv AS
(
    SELECT  dkey, device_type
    FROM    (
                SELECT  NULLIF(REGEXP_EXTRACT(device_id,'^([^$_]+)',1),'')                       AS dkey
                        ,CASE WHEN LOWER(os) IN ('ios','android','harmonyos') THEN '手机' ELSE '电脑' END AS device_type
                        ,ROW_NUMBER() OVER (PARTITION BY NULLIF(REGEXP_EXTRACT(device_id,'^([^$_]+)',1),'')
                                            ORDER BY event_time, record_id)                      AS rn
                FROM    mc_prd.dwd_pollo_behavior_base_page_view_dip
                WHERE   p_date >= TO_CHAR(DATEADD(TO_DATE('${p_date}','yyyymmdd'),-2,'dd'),'yyyymmdd')
                AND     p_date <= '${p_date}'
                AND     platform_type = 'WEB'
                AND     LOWER(os) IN ('ios','android','harmonyos','windows','mac os','linux','chromium os','ubuntu','debian','fedora')
                AND     NULLIF(REGEXP_EXTRACT(device_id,'^([^$_]+)',1),'') IS NOT NULL
            ) t
    WHERE   rn = 1
)
,new_attr AS
(
    SELECT  a.uid, a.register_time, a.register_date
            ,CASE WHEN a.attribution_source = 2L THEN a.install_time ELSE COALESCE(l.anon_time, a.register_time) END AS delivery_time
            ,CASE WHEN a.attribution_source = 2L THEN 3 WHEN l.uid IS NOT NULL THEN 1 ELSE 2 END                       AS delivery_basis
            ,a.source_end, a.ad_platform, a.campaign_id, a.adgroup_id, a.reg_country
            ,IF(a.attribution_source = 2L, '不适用', NVL(g.visit_language, '未知'))                                    AS visit_language
            ,CAST(a.attribution_source AS INT)                                                                         AS attribution_source
            ,a.rule_id
            ,TO_CHAR(a.register_date,'yyyymmdd')                                                                       AS reg_ymd
            ,CASE WHEN a.attribution_source = 2L THEN '不适用'
                  ELSE COALESCE(CASE LOWER(REGEXP_EXTRACT(a.first_visit_url,'(?i)[?&]device=([^&#]*)',1))
                                     WHEN 'c' THEN '电脑' WHEN 'm' THEN '手机' WHEN 't' THEN '平板' END
                               ,dl.device_type, dp.device_type, '未知') END                                   AS device_type
    FROM    ad_user a
    LEFT JOIN fv_link l ON a.uid = l.uid
    LEFT JOIN lang g    ON a.uid = g.uid
    LEFT JOIN dev_lp dl ON dl.dkey = a.dkey
    LEFT JOIN dev_pv dp ON dp.dkey = a.dkey
)
-- ============================ 增量：更早注册、最近有支付变化的人所在分区（全量时为空）============================
-- 回看：07 点那次回看到当天 00:00（接住凌晨全量读完之后的变化），其余整点回看 2 小时。
--   '07' 是 cron 的第一个白天整点；全量 / 增量的切换（usr、old_keep、pay_chg 里的 '${run_hour}' < / >= '07'）也绑在 '07' 上，改 cron 时要一起改
,pay_chg AS
(
    SELECT  DISTINCT TRIM(user_id) AS uid
    FROM    mc_prd.ods_external_video_pollo_payment_records_sub_rt
    WHERE   '${run_hour}' >= '07'
    AND     date_updated >= CAST(TO_CHAR(DATEADD(TO_DATE('${p_date}${run_hour}','yyyymmddhh'), IF('${run_hour}' = '07', -7, -2),'hh'),'yyyy-mm-dd hh:mi:ss') AS TIMESTAMP)
    AND     NULLIF(TRIM(user_id),'') IS NOT NULL
)
-- 表里已有、注册日早于昨天的人：投放与匹配字段一经算出不再变（设备号会被后来的登录改写、adid 会被同设备别的账号占用，
--   全量重算会让历史投放日天天变）；只有收益每次重算。规则维改口径见头注释【运维】。
,prev AS
(
    SELECT  uid, register_time, delivery_date, delivery_time, delivery_basis, reg_lag_days, source_end, ad_platform
            ,campaign_id, adgroup_id, reg_country, visit_language, attribution_source, rule_id, device_type, p_date
    FROM    dws_pollo_ad_delivery_reg_user_dip
    WHERE   p_date >= '20250101'
    AND     p_date < TO_CHAR(DATEADD(TO_DATE('${p_date}','yyyymmdd'),-1,'dd'),'yyyymmdd')
)
-- 表里已有的注册日分区（首灌、清表重建时为空 → 全部补进来）
,prev_part AS
(
    SELECT  DISTINCT p_date
    FROM    prev
)
-- Adjust 映射行 p_date-3 起才建的人（映射晚到）。映射一人一行（user_id 唯一），adid 是该用户第一次带 adid 请求时的设备，之后不改；
--   updated_date 只在 idfa 变化时刷新（都是老用户），所以按建行时间取
,map_recent AS
(
    SELECT  DISTINCT NULLIF(TRIM(user_id),'') AS uid
    FROM    mc_prd.ods_video_pollo_adjust_user_info_df
    WHERE   TO_CHAR(created_date,'yyyymmdd') >= TO_CHAR(DATEADD(TO_DATE('${p_date}','yyyymmdd'),-3,'dd'),'yyyymmdd')
    AND     NULLIF(TRIM(user_id),'') IS NOT NULL
)
-- 沿用原值的老行：全量 = 全部；增量 = 最近有支付变化的人所在的分区（整分区带过，收益下面重算）
,old_keep AS
(
    SELECT  *
    FROM    prev
    WHERE   '${run_hour}' < '07'
    UNION ALL
    SELECT  o.*
    FROM    prev o
    LEFT SEMI JOIN (SELECT DISTINCT r.p_date FROM prev r JOIN pay_chg c ON r.uid = c.uid) a
    ON      o.p_date = a.p_date
    WHERE   '${run_hour}' >= '07'
)
-- ============================ 本次输出的人（不含收益）============================
,out_attr AS
(
    -- 新算的人：昨天、今天注册的全部重算；更早注册、表里还没有的只补三类（只在全量时出现；增量时 new_attr 只有窗口内的人，条件恒成立）
    SELECT  n.uid, n.register_time
            ,CAST(n.delivery_time AS DATE)                                                              AS delivery_date
            ,n.delivery_time, n.delivery_basis
            ,CAST(DATEDIFF(n.register_date, CAST(n.delivery_time AS DATE), 'dd') AS INT)                AS reg_lag_days
            ,n.source_end, n.ad_platform, n.campaign_id, n.adgroup_id, n.reg_country, n.visit_language, n.attribution_source, n.rule_id
            ,n.device_type
            ,n.reg_ymd                                                                                  AS p_date
    FROM    new_attr n
    LEFT ANTI JOIN prev p
    ON      n.uid = p.uid
    LEFT JOIN prev_part pp  ON pp.p_date = n.reg_ymd
    LEFT JOIN map_recent mr ON mr.uid = n.uid
    WHERE   pp.p_date IS NULL                                                                        -- 该注册日分区表里还没有：首灌 / 清表重建
    OR      n.reg_ymd >= TO_CHAR(DATEADD(TO_DATE('${p_date}','yyyymmdd'),-3,'dd'),'yyyymmdd')       -- 窗口两天 + 防漏跑两天
    OR      (n.attribution_source = 2 AND mr.uid IS NOT NULL)                                        -- Adjust 映射晚到的 App 用户
    UNION ALL
    SELECT  uid, register_time, delivery_date, delivery_time, delivery_basis, reg_lag_days, source_end, ad_platform
            ,campaign_id, adgroup_id, reg_country, visit_language, attribution_source, rule_id, device_type, p_date
    FROM    old_keep
)
-- ============================ 收益：按单计算 ============================
,fx AS
(
    SELECT  fx_ymd, cur, exchange_rate
    FROM    (
                SELECT  p_date AS fx_ymd, UPPER(base_currency_code) AS cur, exchange_rate
                        ,ROW_NUMBER() OVER (PARTITION BY p_date, UPPER(base_currency_code) ORDER BY stat_date DESC, etl_time DESC) AS rn
                FROM    mc_prd.dim_pollo_common_global_exchange_rate_dip
                WHERE   p_date >= '20260522' AND quote_currency_code = 'USD'
            ) t
    WHERE   rn = 1
)
,pay_ord AS
(
    SELECT  CAST(s.id AS BIGINT)                                                                         AS order_id
            ,TRIM(s.user_id)                                                                             AS uid
            ,s.date_created                                                                              AS pay_time
            ,TO_CHAR(s.date_created,'yyyymmdd')                                                          AS pay_ymd
            ,CASE WHEN s.description = 'subscription_create' THEN 'SUB_NEW'
                  WHEN s.description = 'api credits'         THEN 'API'
                  ELSE 'OTHER' END                                                                       AS kind
            ,CAST(s.amount_received AS DECIMAL(38,10)) * f.exchange_rate / 100                            AS amount_usd   -- 缺汇率为 NULL
    FROM    mc_prd.ods_external_video_pollo_payment_records_sub_rt s
    LEFT JOIN fx f
    ON      f.cur = UPPER(s.currency)
    AND     f.fx_ymd = GREATEST(TO_CHAR(DATEADD(s.date_created,-2,'dd'),'yyyymmdd'),'20260522')
    WHERE   s.amount_received > 0
    AND     NULLIF(TRIM(s.user_id),'') IS NOT NULL
    AND     TRIM(COALESCE(s.filter_reason,'')) = ''                                                      -- 剔除风控单
)
,first_ord AS
(
    SELECT  order_id, kind AS first_kind
    FROM    (
                SELECT  order_id, kind, ROW_NUMBER() OVER (PARTITION BY uid, kind ORDER BY pay_time, order_id) AS rn
                FROM    pay_ord
                WHERE   kind IN ('SUB_NEW','API')
            ) t
    WHERE   rn = 1
)
,pay_d AS
(
    SELECT  o.uid, p.amount_usd, f.first_kind
            ,DATEDIFF(TO_DATE(p.pay_ymd,'yyyymmdd'), TO_DATE(TO_CHAR(o.delivery_date,'yyyymmdd'),'yyyymmdd'), 'dd') AS d
    FROM    out_attr o
    JOIN    pay_ord p ON p.uid = o.uid
    LEFT JOIN first_ord f ON f.order_id = p.order_id
)
,rev AS
(
    SELECT  uid
            ,SUM(IF(d <= 0,   amount_usd, 0)) AS gmv_usd_d0
            ,SUM(IF(d <= 14,  amount_usd, 0)) AS gmv_usd_d14
            ,SUM(IF(d <= 30,  amount_usd, 0)) AS gmv_usd_d30
            ,SUM(IF(d <= 60,  amount_usd, 0)) AS gmv_usd_d60
            ,SUM(IF(d <= 90,  amount_usd, 0)) AS gmv_usd_d90
            ,SUM(IF(d <= 180, amount_usd, 0)) AS gmv_usd_d180
            ,SUM(IF(d <= 360, amount_usd, 0)) AS gmv_usd_d360
            ,SUM(amount_usd)                  AS gmv_usd_all
            ,COUNT(IF(d <= 0,   1, NULL))     AS order_cnt_d0
            ,COUNT(IF(d <= 14,  1, NULL))     AS order_cnt_d14
            ,COUNT(IF(d <= 30,  1, NULL))     AS order_cnt_d30
            ,COUNT(IF(d <= 60,  1, NULL))     AS order_cnt_d60
            ,COUNT(IF(d <= 90,  1, NULL))     AS order_cnt_d90
            ,COUNT(IF(d <= 180, 1, NULL))     AS order_cnt_d180
            ,COUNT(IF(d <= 360, 1, NULL))     AS order_cnt_d360
            ,COUNT(1)                         AS order_cnt_all
            ,SUM(IF(first_kind = 'SUB_NEW' AND d <= 0,  amount_usd, 0)) AS first_sub_gmv_usd_d0
            ,SUM(IF(first_kind = 'SUB_NEW' AND d <= 14, amount_usd, 0)) AS first_sub_gmv_usd_d14
            ,SUM(IF(first_kind = 'SUB_NEW',             amount_usd, 0)) AS first_sub_gmv_usd_all
            ,SUM(IF(first_kind = 'API'     AND d <= 0,  amount_usd, 0)) AS first_api_gmv_usd_d0
            ,SUM(IF(first_kind = 'API'     AND d <= 14, amount_usd, 0)) AS first_api_gmv_usd_d14
            ,SUM(IF(first_kind = 'API',                 amount_usd, 0)) AS first_api_gmv_usd_all
            ,COUNT(IF(first_kind IS NOT NULL AND d <= 0,  1, NULL))     AS first_purchase_order_cnt_d0
            ,COUNT(IF(first_kind IS NOT NULL AND d <= 14, 1, NULL))     AS first_purchase_order_cnt_d14
            ,COUNT(first_kind)                                          AS first_purchase_order_cnt_all
            -- 2026-11-18 加首购 D30~D360（订阅CAC / 订阅LTV 要 8 个窗口，Lydia 定），算法同 D0 / D14
            ,COUNT(IF(first_kind IS NOT NULL AND d <= 30,  1, NULL))    AS first_purchase_order_cnt_d30
            ,COUNT(IF(first_kind IS NOT NULL AND d <= 60,  1, NULL))    AS first_purchase_order_cnt_d60
            ,COUNT(IF(first_kind IS NOT NULL AND d <= 90,  1, NULL))    AS first_purchase_order_cnt_d90
            ,COUNT(IF(first_kind IS NOT NULL AND d <= 180, 1, NULL))    AS first_purchase_order_cnt_d180
            ,COUNT(IF(first_kind IS NOT NULL AND d <= 360, 1, NULL))    AS first_purchase_order_cnt_d360
    FROM    pay_d
    WHERE   d >= 0                                                                                       -- 投放日之前的支付不进任何窗口
    GROUP BY uid
)

SELECT  o.uid
        ,CURRENT_TIMESTAMP()                                         AS etl_time
        ,o.register_time
        ,o.delivery_date
        ,o.delivery_time
        ,CAST(o.delivery_basis AS INT)                               AS delivery_basis
        ,o.reg_lag_days
        ,o.source_end
        ,o.ad_platform
        ,o.campaign_id
        ,o.adgroup_id
        ,o.reg_country
        ,o.visit_language
        ,o.attribution_source
        ,o.rule_id
        ,CAST(NVL(r.gmv_usd_d0,   0) AS DECIMAL(18,6))               AS gmv_usd_d0
        ,CAST(NVL(r.gmv_usd_d14,  0) AS DECIMAL(18,6))               AS gmv_usd_d14
        ,CAST(NVL(r.gmv_usd_d30,  0) AS DECIMAL(18,6))               AS gmv_usd_d30
        ,CAST(NVL(r.gmv_usd_d60,  0) AS DECIMAL(18,6))               AS gmv_usd_d60
        ,CAST(NVL(r.gmv_usd_d90,  0) AS DECIMAL(18,6))               AS gmv_usd_d90
        ,CAST(NVL(r.gmv_usd_d180, 0) AS DECIMAL(18,6))               AS gmv_usd_d180
        ,CAST(NVL(r.gmv_usd_d360, 0) AS DECIMAL(18,6))               AS gmv_usd_d360
        ,CAST(NVL(r.gmv_usd_all,  0) AS DECIMAL(18,6))               AS gmv_usd_all
        ,NVL(r.order_cnt_d0,   0)                                    AS order_cnt_d0
        ,NVL(r.order_cnt_d14,  0)                                    AS order_cnt_d14
        ,NVL(r.order_cnt_d30,  0)                                    AS order_cnt_d30
        ,NVL(r.order_cnt_d60,  0)                                    AS order_cnt_d60
        ,NVL(r.order_cnt_d90,  0)                                    AS order_cnt_d90
        ,NVL(r.order_cnt_d180, 0)                                    AS order_cnt_d180
        ,NVL(r.order_cnt_d360, 0)                                    AS order_cnt_d360
        ,NVL(r.order_cnt_all,  0)                                    AS order_cnt_all
        ,CAST(NVL(r.first_sub_gmv_usd_d0,  0) AS DECIMAL(18,6))      AS first_sub_gmv_usd_d0
        ,CAST(NVL(r.first_sub_gmv_usd_d14, 0) AS DECIMAL(18,6))      AS first_sub_gmv_usd_d14
        ,CAST(NVL(r.first_sub_gmv_usd_all, 0) AS DECIMAL(18,6))      AS first_sub_gmv_usd_all
        ,CAST(NVL(r.first_api_gmv_usd_d0,  0) AS DECIMAL(18,6))      AS first_api_gmv_usd_d0
        ,CAST(NVL(r.first_api_gmv_usd_d14, 0) AS DECIMAL(18,6))      AS first_api_gmv_usd_d14
        ,CAST(NVL(r.first_api_gmv_usd_all, 0) AS DECIMAL(18,6))      AS first_api_gmv_usd_all
        ,NVL(r.first_purchase_order_cnt_d0,  0)                      AS first_purchase_order_cnt_d0
        ,NVL(r.first_purchase_order_cnt_d14, 0)                      AS first_purchase_order_cnt_d14
        ,NVL(r.first_purchase_order_cnt_all, 0)                      AS first_purchase_order_cnt_all
        ,o.device_type                                                                 -- 2026-11-18 追加在末尾（列序即写入顺序）
        ,NVL(r.first_purchase_order_cnt_d30,  0)                     AS first_purchase_order_cnt_d30    -- 2026-11-18 追加在末尾
        ,NVL(r.first_purchase_order_cnt_d60,  0)                     AS first_purchase_order_cnt_d60
        ,NVL(r.first_purchase_order_cnt_d90,  0)                     AS first_purchase_order_cnt_d90
        ,NVL(r.first_purchase_order_cnt_d180, 0)                     AS first_purchase_order_cnt_d180
        ,NVL(r.first_purchase_order_cnt_d360, 0)                     AS first_purchase_order_cnt_d360
        ,o.p_date
FROM    out_attr o
LEFT JOIN rev r
ON      r.uid = o.uid
;
