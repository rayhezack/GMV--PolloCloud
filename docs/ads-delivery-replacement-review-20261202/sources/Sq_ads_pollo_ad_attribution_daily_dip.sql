-- ====================================================================================================
-- ads_pollo_ad_attribution_daily_dip  广告归因日报表（统计日：cohort 列按注册日，投放列按花费日）
-- 版本 v1.2（2026-10-21）：Naver / Yahoo 的国家默认 kr / jp（花费 DWD 起默认；接不上花费行的 Naver / Yahoo 用户也记 kr / jp，用户定）
-- 正式版本 v1.1（2026-10-14）：新增首购/复购及产品筛选维度，投放指标仅保留在ALL汇总行
-- 周 / 月: 没有独立的周表、月表，从本日表按周或按月汇总
-- 上游  : Sq_dws_pollo_ad_attribution_user_dip.sql / Sq_dws_pollo_ad_cost_daily_dip.sql
--         mc_prd.dws_pollo_transaction_user_pay_daily_dip / mc_prd.dwd_pollo_marketing_adjust_attribution_event_dip
--         （2026-11-23 支付由旧表 dws_pollo_transaction_user_payment_kpi_daily_dip 切到数仓新表，旧表 12-03 下线；
--           非风控且实收 > 0、金额取 amount_received_usd 复刻旧表的行；每次回刷近 181 天，8~9 月旧表漏的晚到续费随之补上）
-- ====================================================================================================
--
-- 【定位】
--   回答「某天注册进来、归到某条广告的这批用户，花了多少钱买来，之后 N 天付了多少钱，多久回本」。
--   一行 = 统计日 × 端 × 广告平台码 × campaign × adgroup × 国家 × product_type × is_first_purchase。
--   表内只存可加总量（花费、曝光、点击、安装、cohort 人数、N 日累计 GMV），LTV / ROAS / CAC / CPC / ROI 在查询时先上卷再相除。
--   p_date = 统计日一天一分区，不同列的统计日含义不同：
--     cohort 列（cohort_user_cnt / gmv_usd_dN）= 注册日；投放列（impressions / clicks / cost_usd）= 花费日；install_cnt = 安装日。
--     钱和人只是按同一日历日对齐，不是「这笔钱带来了这些人」，所以 CAC / ROAS 只能按周或按月汇总后算。
--   查区间用 p_date BETWEEN 后 SUM 再相除，不是快照表。
--
-- 【口径】
--   维度            六个维度全部是投放侧客观键，且以广告花费侧为准：用户先按 日 × 端 × 平台 × campaign × adgroup 去找当天的花费行，
--                   找到则国家取花费侧（该广告当天投多国时，用户注册国在定向国之内则保留注册国，不在则归到当天花费最大的国家）；
--                   找不到花费行则 campaign / adgroup / country 全部兜底为「未知」
--                   （Naver 的 country 记 kr、Yahoo 记 jp，平台默认，用户 2026-10-21 定）。
--                   所有维度字段恒非空：空值与上游字面 'unknown' 占位一律写成「未知」，不留 NULL。
--                   不含渠道分类（channel / channel_platform / channel_category / is_paid）：直连花费行没有 utm 也没有 Adjust network，
--                   渠道分类只在用户侧成立，花费归不到渠道与类别上。要按渠道分析去 dws_pollo_ad_attribution_user_dip。
--                   ad_platform 恒非空：自然量 / SEO / 联盟 / 达人直付等非投放来源不进本表，
--                   因此 SUM(cohort_user_cnt) 只等于归到广告平台的注册用户数，不等于全部注册用户数。
--   Cohort 用户数   注册日 = 统计日的注册用户（业务用户表 email 非空，含 App 注册），按其注册归因落维度。
--                   注册归因：Web 取业务用户表 first_visit_url（注册时记录的首次访问落地 URL）解析；
--                   App 取 Adjust 首次 install 归因（adid → user_id，campaign / adgroup 名末尾括号带 id）。
--                   不使用匿名访客触点与访客身份拼接：App 20260706 前不产生访客账号、埋点 anon_id 恒为 null，
--                   Web 的 ad_attribution 埋点 20260518 才上线，只有注册用户这一层两端全历史连续。
--   广告花费 / 曝光 / 点击   按花费日落分区，与用户哪天注册无关。取 dws_pollo_ad_cost_daily_dip 同日同键，本表不再聚合。
--                   任意区间 SUM(cost_usd) = 花费表同区间 SUM（20260101~20261007 按 日 × 端 逐日核对差 0）。
--                   ★最新分区当天的 APP 花费未结清（20261007 实测仅为前一天的 49%，Meta 37%），统计截到最新分区前一天。
--   安装数          仅 App：Adjust 安装事件按安装日、付费 network 计数（adid 去重），network 经规则维 app 段映射到 ad_platform，
--                   campaign / adgroup 取 Adjust 名末尾括号里的数字 id。自然量 / Pollo 自有 / Google Organic Search 等非付费 network 不计。
--                   ★安装事件没有国家字段：安装数落在该 (日, 平台, campaign, adgroup) 当天花费最大的国家行上，
--                     所以按 campaign 及以上汇总准确，按国家下钻时安装数只是近似。Web 端为 NULL（不适用），不是 0。
--                   ★安装日 ≠ 注册日：安装数与花费同属「当日投放表现」，与 cohort_user_cnt 不同源，两者不应相减。
--   N 日累计 GMV    cohort 用户注册后 0..N 日内支付成功金额 USD（毛支付不扣退款，ALL 为全部产品），N ∈ {0,3,7,14,30,60,90,180}；
--                   「N 日内」= 0 <= 支付日 − 注册日 <= N，含注册当日与第 N 日；注册前的支付（先付后注册）计入 D0。
--                   按注册日归属：同一用户 N 日内的支付全部记回其注册日那一行，与支付日、花费日无关；单点归因到其注册来源的广告。
--                   滚动累积：注册日 + N 之后定格；窗口未到期的 cohort 该列是截至观测日的部分值，看板须标注观测日。
--
-- 【指标与公式】（表内列 → 查询时算）
--   广告花费        cost_usd                                    可加总
--   曝光量          impressions                                 只用于成本解释，不进 LTV
--   点击量          clicks                                      只用于 CPC
--   安装数          install_cnt                                 仅 App；CPI = SUM(cost_usd) / SUM(install_cnt)
--   Cohort 用户数   cohort_user_cnt                             CAC / LTV 的固定分母，窗口变长分母不变
--   N 日累计 GMV    gmv_usd_dN                                  可加总
--   N 日 LTV        SUM(gmv_usd_dN) / SUM(cohort_user_cnt)
--   ROAS            SUM(gmv_usd_dN) / SUM(cost_usd)             GMV 按注册日、花费按花费日，与 CAC 同理只能按周 / 月算
--   CAC             SUM(cost_usd) / SUM(cohort_user_cnt)        同期比值（钱按花费日、人按注册日），须按周 / 月 × 平台对齐；
--                                                               分母是投放归因注册用户（202608~09 占全部注册 64.9%），不是付费用户
--   CPC             SUM(cost_usd) / SUM(clicks)
--   ROI             D180 LTV / CAC = SUM(gmv_usd_d180) / SUM(cost_usd)   >= 1 表示 180 天内回本
--
-- 【怎么用这张表】
--   1. 平台级最可靠：按 ad_platform 汇总时花费与用户两侧都完整，CAC / LTV / ROAS / CPC 直接相除即可，无需过滤 match_level。
--      实测任意区间 SUM(cost_usd) 与 dwd_pollo_ad_cost_daily_dip 恒等，SUM(cohort_user_cnt) 与注册归因表投放侧用户数恒等。
--   2. 算 GMV / LTV 不要过滤 match_level：GMV 只存在于有用户的行（1 和 3），match_level = 4 行的 GMV 恒为 0。
--      只有做「这笔钱带来了这些人」的单广告归因时才加 match_level = 1，且要说明分母不含未匹配到用户的花费。
--   3. 日粒度不要算 CAC / ROAS：花费按花费日落、用户按注册日落，同一条广告的钱和人常落在不同日期行上。
--      按周或按月汇总后错位基本抵消。实测 20260401~0930：WEB google 日 CAC 0.70~1.51、月 CAC 1.03~1.21；
--      APP meta 日 CAC 1.75~22.57、月 CAC 2.93~7.84，对日 CAC 取平均比按月汇总高 41%（2026-04）。
--      App 投放归因用户约 90% 安装当天注册，其余晚 1 天到 30 天以上（202608~09 tiktok 超过 30 天的占 14.2%）。
--      统计区间截到最新分区前一天（最新一天 APP 花费未结清）。
--   4. 能下钻到 campaign 的：Web google / bing（跟踪模板带 campaignid 宏）；App meta / google / asa / tiktok（Adjust 名末尾括号带 id）。
--      Yahoo 花费只到账户级，本表每天只有一行（未知, 未知, jp），match_level = 1 是「未知」撞「未知」的假匹配，不能下钻。
--      X / Reddit / Naver 的落地 URL 只有投手写的 utm_campaign 文案串，不含平台数字 ID，用户侧解析出的 campaign_id 为 0；
--      Meta Web 落地 URL 基本不带 campaignid。这几个平台只能看平台级，下钻会看到「有花费零注册」，那是键接不上不是投放无效。
--      ★Web google 的 PMax / DG 类用户侧 adgroup 为空，本表按 日 + campaign + adgroup 接花费会接不上、落「未知」
--        （202608~09 有 16 个 campaign 共 $29.5k 显示 0 注册）。campaign 级 CAC 请把 dws_pollo_ad_cost_daily_dip 与
--        dws_pollo_ad_attribution_user_dip 各自按 月 × campaign 汇总后再关联。
--
-- 【已知限制】
--   1. 本表没有访客：注册转化率、访客规模不在这里。
--   2. Yahoo 花费只到账户级（代理商 Adam ROI 接口只给账户级日消耗），campaign 级永远接不上；
--      其用户侧带 campaignid 的比例 2026-01~07 约 99%，08 月起约 97%。
--   3. Yandex 有注册用户但花费源未接入：没有花费行时 SUM(cost_usd) 为 NULL，CAC 显示 NULL（不是 0）、ROAS 无穷大，需单独标注或排除。
--      LinkedIn 只在 2026-05 有花费、无注册。Snapchat / Kwai 有用户但花费为 0 或无花费行，同类问题，量小。
--   4. Meta Web 的 fbclid 流量归自然量（规则 web-nat-01）不进本表，且落地 URL 仅 2.53% 带 campaign_id，
--      故 Meta Web 的 cohort 偏少、CAC 偏高，与 Google / Bing 不在同一可比轴上。
--   5. APP google 在 2026-01~03 有 Adjust→Google 安装归因断档，该区间 CAC / ROAS 不可用；
--      可用区间从 2026-04-01 起。
--      first_visit_url 只记第一次访问的落地 URL：用户先自然访问、后来点广告再注册会归自然量，这是注册归因的定义。
--   6. 国家两侧语义不同：花费侧是投放定向国，用户侧原本是注册国。本表已统一为花费侧定向国，
--      注册国不在定向国之内的用户被改判到当天花费最大的国家。
--   7. 花费日跨平台时区混合，日粒度 ROI 不进决策。
--   8. D180 成熟 cohort 目前只有 2026-03 及以前的注册月。
--   9. Web x 的注册用户来自达人帖（utm_source=xcom，规则 web-kol-01），花费却是 X Ads 投放，人和钱不同源，CAC 无意义；
--      X / Reddit 花费在 20260820 之后为空（是否真停投待投放确认）。
--
--  （以上实测数字为 2026-10-08 生产库核查结果）
--
-- 【字段说明】
--   stat_date            统计日 = p_date：cohort 列为注册日，投放列（曝光 / 点击 / 花费）为花费日，install_cnt 为安装日
--   source_end           端 APP|WEB；cohort 侧 = 注册端（reg_source 归一），花费侧 = 花费表 source_end
--   ad_platform          广告平台小写码，两侧同源的对齐键，恒非空
--   campaign_id / adgroup_id  以花费侧为准；用户接不上花费行、或该平台无此层时为「未知」
--   country              以投放定向国为准（花费侧）；用户按上述规则改判到花费侧国家，接不上花费行的为「未知」（Naver 记 kr、Yahoo 记 jp）
--   campaign_name / adgroup_name  取花费侧最近日期的名字，保证同一 (ad_platform, id) 全表只有一个名字；无则「未知」
--   match_level          按整行的键（日 + 端 + 平台 + campaign + adgroup + 国家）逐行判定，不是平台级判定：
--                        1 有花费且有 cohort 用户 / 3 有 cohort 用户当日该键无花费 / 4 有花费当日该键无注册用户 /
--                        5 该键当日只有 Adjust 安装、既无花费也无注册。
--                        单看一行说明不了投放效果：一条广告同时投多国时，没有注册的国家行天然是 4。
--                        ★算 CPI 不要过滤 match_level：安装分布在 1/3/4/5 四类行上，只取 1 会同时砍掉 32% 花费与 15% 安装。
--   impressions / clicks / cost_usd  花费日 = 统计日；花费表同日同键值，落在 match_level 1/4 行
--   install_cnt          仅 App 安装数（按安装日、adid 去重、付费 network）；Web 为 NULL 表示不适用，不是零安装；国家维度为近似值
--   cohort_user_cnt      注册日 = 统计日、归因到广告平台、按注册归因落本行的注册用户数；不含自然量，不等于全部注册用户数
--   gmv_usd_d0 ~ d180    本行 cohort 用户注册后 0..N 日累计支付 USD，按注册日归属；D0 含注册前支付；窗口未到期为部分值
--   product_type       ALL=全部产品总GMV；API=api credits；SUBSCRIPTION_NEW=subscription_create。
--                      只有 API 和 SUBSCRIPTION_NEW 生成首购明细，ALL 行保留全部产品金额。
--   is_first_purchase  STRING值：1=首购、0=复购、汇总=全部产品总量；不留空值。
--                      cohort_user_cnt、花费、曝光、点击、安装只落 ALL 行，不按产品或首购维度复制。
--
-- ----------------------------------------------------------------------------------------------------
-- CREATE TABLE IF NOT EXISTS ads_pollo_ad_attribution_daily_dip
-- (
--      stat_date              DATE          COMMENT '统计日:cohort列(cohort_user_cnt/gmv_usd_dN)=注册日;投放列(impressions/clicks/cost_usd)=花费日;install_cnt=安装日;钱和人按同日对齐,CAC/ROAS须按周或月汇总,不能按日算'
--     ,etl_time               TIMESTAMP     COMMENT 'ETL写入时间'
--   -- ===== 维度(全部为投放侧客观键,以花费侧为准,恒非空) =====
--     ,source_end             STRING        COMMENT '端:APP|WEB'
--     ,ad_platform            STRING        COMMENT '广告平台码:google|bing|meta|x|naver|reddit|linkedin|asa|tiktok|appier|mtg|kwai|snapchat|yahoo|yandex;恒非空'
--     ,campaign_id            STRING        COMMENT '广告系列ID;以花费侧为准,接不上为未知;恒非空'
--     ,adgroup_id             STRING        COMMENT '广告组ID;以花费侧为准,接不上为未知;恒非空'
--     ,country                STRING        COMMENT '国家ISO2(投放定向国);以花费侧为准,接不上为未知(Naver记kr、Yahoo记jp,平台默认);恒非空'
--     ,campaign_name          STRING        COMMENT '广告系列名;取花费侧最近日期的名字;无则未知'
--     ,adgroup_name           STRING        COMMENT '广告组名;取花费侧最近日期的名字;无则未知'
--     ,match_level            BIGINT        COMMENT '花费与cohort对齐状态(逐行判定):1-有花费且有用户|3-有用户无花费|4-有花费无用户|5-仅有安装(无花费无用户);算CAC/ROAS/CPI不要按此列过滤'
--   -- ===== 当日投放表现(花费日=统计日) =====
--     ,impressions            BIGINT        COMMENT '曝光量(花费日=统计日)'
--     ,clicks                 BIGINT        COMMENT '点击量(花费日=统计日)'
--     ,install_cnt            BIGINT        COMMENT 'App安装数(按安装日,adid去重,仅付费network);Web为NULL表示不适用;国家维度为近似值'
--     ,cost_usd               DECIMAL(18,4) COMMENT '广告花费USD(花费日=统计日,与注册无关);最新分区当天APP花费未结清,统计请截到最新分区前一天'
--   -- ===== 注册 cohort(注册日=统计日) =====
--     ,cohort_user_cnt        BIGINT        COMMENT '注册日=统计日且归因到广告平台的注册用户数(email非空,含App注册);不含自然量/SEO/联盟/达人直付,不等于全部注册用户'
--     ,gmv_usd_d0             DECIMAL(18,6) COMMENT '当日累计GMV USD(cohort用户注册当日支付,按注册日归属;含注册前支付;毛支付含IAP不扣退款)'
--     ,gmv_usd_d3             DECIMAL(18,6) COMMENT '3日累计GMV USD(cohort用户注册后0~3日支付,按注册日归属;未满3天为部分值)'
--     ,gmv_usd_d7             DECIMAL(18,6) COMMENT '7日累计GMV USD(cohort用户注册后0~7日支付,按注册日归属;未满7天为部分值)'
--     ,gmv_usd_d14            DECIMAL(18,6) COMMENT '14日累计GMV USD(cohort用户注册后0~14日支付,按注册日归属;未满14天为部分值)'
--     ,gmv_usd_d30            DECIMAL(18,6) COMMENT '30日累计GMV USD(cohort用户注册后0~30日支付,按注册日归属;未满30天为部分值)'
--     ,gmv_usd_d60            DECIMAL(18,6) COMMENT '60日累计GMV USD(cohort用户注册后0~60日支付,按注册日归属;未满60天为部分值)'
--     ,gmv_usd_d90            DECIMAL(18,6) COMMENT '90日累计GMV USD(cohort用户注册后0~90日支付,按注册日归属;未满90天为部分值)'
--     ,gmv_usd_d180           DECIMAL(18,6) COMMENT '180日累计GMV USD(cohort用户注册后0~180日支付,按注册日归属;未满180天为部分值)'
--     ,is_first_purchase      STRING        COMMENT '首购维度:1=首购|0=复购|汇总=全部支付'
--     ,product_type           STRING        COMMENT 'GMV产品筛选:ALL=全部产品|API=api credits|SUBSCRIPTION_NEW=subscription_create'
-- )
-- COMMENT '广告归因日报表:一行=统计日×端×广告平台码×campaign×adgroup×国家×product_type×is_first_purchase;ALL/汇总行承载花费、曝光、点击、安装及cohort用户数,API和SUBSCRIPTION_NEW行仅承载对应GMV;统计日对cohort列(注册人数/N日GMV)=注册日,对花费/曝光/点击=花费日,对install_cnt=安装日;维度以花费侧为准且恒非空,接不上为未知(国家:Naver记kr、Yahoo记jp);不含渠道分类;自然量等非投放来源不进本表;LTV/ROAS/CAC/CPC/ROI查询时先SUM再相除;★禁止按日算CAC/ROAS,须按周或月汇总;★花费统计截到最新分区前一天(最新一天APP花费未结清);★campaign级仅web google/bing与app meta/google/asa/tiktok可下钻,web google的PMax/DG在本表接不上;按p_date区间SUM,非快照表;最近181天每日重刷'
-- PARTITIONED BY (p_date STRING COMMENT '统计日 yyyymmdd,含义同stat_date(cohort列=注册日,投放列=花费日);动态分区,每日回刷最近181天')
-- ;
-- ----------------------------------------------------------------------------------------------------
SET odps.sql.hive.compatible = true
;

INSERT OVERWRITE TABLE ads_pollo_ad_attribution_daily_dip PARTITION (p_date)
-- 花费侧：本表粒度，维度空值兜底未知
WITH cost AS
(
    -- ★DWS 2026-10-19 起多了 channel / language / account 列，同一投放键按语言拆成多行；这里先按本表的 6 个键加总回原粒度，
    --   否则下面按行关联花费会让用户数 / GMV / 安装数重复，cost_dom 也会按单行花费选错主国家
    SELECT  stat_ymd, source_end, ad_platform, campaign_id, adgroup_id, country
            ,MAX(campaign_name)                       AS campaign_name
            ,MAX(adgroup_name)                        AS adgroup_name
            ,SUM(impressions)                         AS impressions
            ,SUM(clicks)                              AS clicks
            ,CAST(SUM(cost_usd) AS DECIMAL(18,4))     AS cost_usd
    FROM    (
                SELECT  p_date AS stat_ymd, source_end, ad_platform
                        ,NVL(NULLIF(LOWER(TRIM(campaign_id)),'unknown'), '未知') AS campaign_id
                        ,NVL(NULLIF(LOWER(TRIM(adgroup_id)),'unknown'),  '未知') AS adgroup_id
                        ,NVL(NULLIF(LOWER(TRIM(country)),'unknown'), '未知')      AS country
                        ,NVL(NULLIF(LOWER(TRIM(campaign_name)),'unknown'), '未知') AS campaign_name
                        ,NVL(NULLIF(LOWER(TRIM(adgroup_name)),'unknown'),  '未知') AS adgroup_name
                        ,impressions, clicks, cost_usd
                FROM    dws_pollo_ad_cost_daily_dip
                WHERE   p_date BETWEEN GREATEST(TO_CHAR(DATEADD(TO_DATE('${p_date}','yyyymmdd'),-180,'dd'),'yyyymmdd'),'20260101') AND '${p_date}'
            ) t
    GROUP BY stat_ymd, source_end, ad_platform, campaign_id, adgroup_id, country
)
-- 投放键(不含国家)当天的国家集合与主国家(花费最大者)，用于把用户与安装数归到花费侧国家
,cost_key AS
(
    SELECT  stat_ymd, source_end, ad_platform, campaign_id, adgroup_id
            ,CONCAT('|', CONCAT_WS('|', COLLECT_SET(country)), '|') AS ctry_set
    FROM    cost
    GROUP BY stat_ymd, source_end, ad_platform, campaign_id, adgroup_id
)
,cost_dom AS
(
    SELECT  stat_ymd, source_end, ad_platform, campaign_id, adgroup_id, country AS dom_country
    FROM    (
                SELECT  stat_ymd, source_end, ad_platform, campaign_id, adgroup_id, country
                        ,ROW_NUMBER() OVER (PARTITION BY stat_ymd, source_end, ad_platform, campaign_id, adgroup_id
                                            ORDER BY cost_usd DESC, country) AS rn
                FROM    cost
            ) t
    WHERE   rn = 1
)
-- 用户侧：投放维度以花费侧为准，接不上则兜底未知
,usr0 AS
(
    SELECT  uid
            ,TO_CHAR(register_date,'yyyymmdd')                                       AS reg_ymd
            ,source_end, ad_platform
            ,NVL(NULLIF(LOWER(TRIM(campaign_id)),'unknown'), '未知')                  AS campaign_id
            ,NVL(NULLIF(LOWER(TRIM(adgroup_id)),'unknown'),  '未知')                  AS adgroup_id
            ,NULLIF(LOWER(TRIM(country)),'unknown')                                  AS reg_country
    FROM    dws_pollo_ad_attribution_user_dip
    WHERE   p_date BETWEEN GREATEST(TO_CHAR(DATEADD(TO_DATE('${p_date}','yyyymmdd'),-180,'dd'),'yyyymmdd'),'20260101') AND '${p_date}'
    AND     ad_platform IS NOT NULL
)
,cohort_user_all AS
(
    SELECT  u.uid, u.reg_ymd, u.source_end, u.ad_platform
            ,IF(k.stat_ymd IS NULL, '未知', u.campaign_id)  AS campaign_id
            ,IF(k.stat_ymd IS NULL, '未知', u.adgroup_id)   AS adgroup_id
            ,CASE WHEN k.stat_ymd IS NULL THEN CASE u.ad_platform WHEN 'naver' THEN 'kr' WHEN 'yahoo' THEN 'jp' ELSE '未知' END   -- 平台默认（用户 2026-10-21 定）
                  WHEN u.reg_country IS NOT NULL AND k.ctry_set LIKE CONCAT('%|', u.reg_country, '|%') THEN u.reg_country
                  ELSE NVL(d.dom_country, '未知') END       AS country
    FROM    usr0 u
    LEFT JOIN cost_key k
    ON      u.reg_ymd = k.stat_ymd AND u.source_end = k.source_end AND u.ad_platform = k.ad_platform
    AND     u.campaign_id = k.campaign_id AND u.adgroup_id = k.adgroup_id
    LEFT JOIN cost_dom d
    ON      u.reg_ymd = d.stat_ymd AND u.source_end = d.source_end AND u.ad_platform = d.ad_platform
    AND     u.campaign_id = d.campaign_id AND u.adgroup_id = d.adgroup_id
)
,cohort AS
(
    SELECT  reg_ymd, source_end, ad_platform, campaign_id, adgroup_id, country
            ,COUNT(DISTINCT uid) AS cohort_user_cnt
    FROM    cohort_user_all
    GROUP BY reg_ymd, source_end, ad_platform, campaign_id, adgroup_id, country
)
-- Eligible first-purchase date is global across WEB/iOS/Android.
-- Only API (api credits) and SUBSCRIPTION + NEW (subscription_create) qualify.
,first_purchase_user AS
(
    SELECT  CAST(user_id AS STRING) AS user_id
            ,MIN(p_date) AS first_purchase_date
    FROM    mc_prd.dws_pollo_transaction_user_pay_daily_dip p
    WHERE   p_date BETWEEN '20241014' AND '${p_date}'
    AND     is_risk_order = 0
    AND     is_amount_received_positive = 1
    AND     (UPPER(product_type) = 'API'
             OR (UPPER(product_type) = 'SUBSCRIPTION' AND UPPER(sub_event) = 'NEW'))
    GROUP BY CAST(user_id AS STRING)
)
,pay_raw AS
(
    SELECT  CAST(user_id AS STRING) AS user_id
            ,p_date AS pay_ymd
            ,UPPER(product_type) AS product_type
            ,UPPER(sub_event) AS sub_event
            ,amount_received_usd AS gross_pay_amount   -- 实收美元(公共汇率维支付日汇率), 复刻旧支付 KPI 表的 gross_pay_amount
    FROM    mc_prd.dws_pollo_transaction_user_pay_daily_dip
    WHERE   p_date BETWEEN '20260101' AND '${p_date}'
    AND     NULLIF(TRIM(user_id),'') IS NOT NULL
    AND     is_risk_order = 0
    AND     is_amount_received_positive = 1
)
,pay AS
(
    -- ALL preserves total GMV across every product. It is intentionally not a first-purchase row.
    SELECT  r.user_id,r.pay_ymd,'ALL' AS product_type
            ,'汇总' AS is_first_purchase
            ,SUM(r.gross_pay_amount) AS amt
    FROM    pay_raw r
    GROUP BY r.user_id,r.pay_ymd

    UNION ALL

    -- Detail rows are limited to api credits and subscription_create.
    SELECT  r.user_id,r.pay_ymd
            ,CASE WHEN r.product_type = 'API' THEN 'API' ELSE 'SUBSCRIPTION_NEW' END AS product_type
            ,IF(r.pay_ymd = f.first_purchase_date,'1','0') AS is_first_purchase
            ,SUM(r.gross_pay_amount) AS amt
    FROM    pay_raw r
    JOIN    first_purchase_user f
    ON      r.user_id = f.user_id
    WHERE   r.product_type = 'API'
            OR (r.product_type = 'SUBSCRIPTION' AND r.sub_event = 'NEW')
    GROUP BY r.user_id,r.pay_ymd
             ,CASE WHEN r.product_type = 'API' THEN 'API' ELSE 'SUBSCRIPTION_NEW' END
             ,IF(r.pay_ymd = f.first_purchase_date,'1','0')
)
,payw AS
(
    SELECT  reg_ymd, source_end, ad_platform, campaign_id, adgroup_id, country
            ,product_type,is_first_purchase
            ,CAST(SUM(IF(d <= 0,   amt, 0)) AS DECIMAL(18,6)) AS gmv_usd_d0
            ,CAST(SUM(IF(d <= 3,   amt, 0)) AS DECIMAL(18,6)) AS gmv_usd_d3
            ,CAST(SUM(IF(d <= 7,   amt, 0)) AS DECIMAL(18,6)) AS gmv_usd_d7
            ,CAST(SUM(IF(d <= 14,  amt, 0)) AS DECIMAL(18,6)) AS gmv_usd_d14
            ,CAST(SUM(IF(d <= 30,  amt, 0)) AS DECIMAL(18,6)) AS gmv_usd_d30
            ,CAST(SUM(IF(d <= 60,  amt, 0)) AS DECIMAL(18,6)) AS gmv_usd_d60
            ,CAST(SUM(IF(d <= 90,  amt, 0)) AS DECIMAL(18,6)) AS gmv_usd_d90
            ,CAST(SUM(IF(d <= 180, amt, 0)) AS DECIMAL(18,6)) AS gmv_usd_d180
    FROM    (
                SELECT  c.reg_ymd, c.source_end, c.ad_platform, c.campaign_id, c.adgroup_id, c.country
                        ,p.product_type,p.is_first_purchase,p.amt
                        ,DATEDIFF(TO_DATE(p.pay_ymd,'yyyymmdd'), TO_DATE(c.reg_ymd,'yyyymmdd'), 'dd') AS d
                FROM    cohort_user_all c
                JOIN    pay p ON c.uid = p.user_id
            ) t
    GROUP BY reg_ymd, source_end, ad_platform, campaign_id, adgroup_id, country
             ,product_type,is_first_purchase
)
,attr AS
(
    SELECT  reg_ymd, source_end, ad_platform, campaign_id, adgroup_id, country
            ,product_type,is_first_purchase
            ,SUM(cohort_user_cnt) AS cohort_user_cnt
            ,CAST(SUM(gmv_usd_d0)   AS DECIMAL(18,6)) AS gmv_usd_d0
            ,CAST(SUM(gmv_usd_d3)   AS DECIMAL(18,6)) AS gmv_usd_d3
            ,CAST(SUM(gmv_usd_d7)   AS DECIMAL(18,6)) AS gmv_usd_d7
            ,CAST(SUM(gmv_usd_d14)  AS DECIMAL(18,6)) AS gmv_usd_d14
            ,CAST(SUM(gmv_usd_d30)  AS DECIMAL(18,6)) AS gmv_usd_d30
            ,CAST(SUM(gmv_usd_d60)  AS DECIMAL(18,6)) AS gmv_usd_d60
            ,CAST(SUM(gmv_usd_d90)  AS DECIMAL(18,6)) AS gmv_usd_d90
            ,CAST(SUM(gmv_usd_d180) AS DECIMAL(18,6)) AS gmv_usd_d180
    FROM    (
                SELECT  reg_ymd, source_end, ad_platform, campaign_id, adgroup_id, country
                        ,'ALL' AS product_type
                        ,'汇总' AS is_first_purchase
                        ,cohort_user_cnt
                        ,CAST(0 AS DECIMAL(18,6)) AS gmv_usd_d0,  CAST(0 AS DECIMAL(18,6)) AS gmv_usd_d3
                        ,CAST(0 AS DECIMAL(18,6)) AS gmv_usd_d7,  CAST(0 AS DECIMAL(18,6)) AS gmv_usd_d14
                        ,CAST(0 AS DECIMAL(18,6)) AS gmv_usd_d30, CAST(0 AS DECIMAL(18,6)) AS gmv_usd_d60
                        ,CAST(0 AS DECIMAL(18,6)) AS gmv_usd_d90, CAST(0 AS DECIMAL(18,6)) AS gmv_usd_d180
                FROM    cohort
                UNION ALL
                SELECT  reg_ymd, source_end, ad_platform, campaign_id, adgroup_id, country
                        ,product_type
                        ,is_first_purchase
                        ,0L AS cohort_user_cnt
                        ,gmv_usd_d0, gmv_usd_d3, gmv_usd_d7, gmv_usd_d14, gmv_usd_d30, gmv_usd_d60, gmv_usd_d90, gmv_usd_d180
                FROM    payw
            ) u
    GROUP BY reg_ymd, source_end, ad_platform, campaign_id, adgroup_id, country
             ,product_type,is_first_purchase
)
-- App 安装数：Adjust 安装事件按安装日计数，network 经规则维 app 段映射平台，只取付费 network
,rules_app AS
(
    SELECT  rule_id, priority, network_pattern, platform, is_paid
    FROM    mc_prd.dim_pollo_marketing_ad_channel_mapping_df
    WHERE   source_end = 'app' AND match_type = 'network' AND network_pattern IS NOT NULL
)
,inst_raw AS
(
    SELECT  p_date AS stat_ymd, mmp_ad_adid AS adid, mmp_ad_network_name AS network
            ,NVL(NULLIF(REGEXP_EXTRACT(mmp_ad_campaign_name,'\\((\\d+)\\)\\s*$',1),''),'未知') AS campaign_id
            ,NVL(NULLIF(REGEXP_EXTRACT(mmp_ad_adgroup_name, '\\((\\d+)\\)\\s*$',1),''),'未知') AS adgroup_id
    FROM    mc_prd.dwd_pollo_marketing_adjust_attribution_event_dip
    WHERE   p_date BETWEEN GREATEST(TO_CHAR(DATEADD(TO_DATE('${p_date}','yyyymmdd'),-180,'dd'),'yyyymmdd'),'20260101') AND '${p_date}'
    AND     NULLIF(TRIM(mmp_ad_adid),'') IS NOT NULL
    AND     LOWER(TRIM(mmp_ad_activity_kind)) = 'install'   -- 只算安装；不过滤会在源表混入其它事件类型时静默虚增
)
,inst_m AS
(
    SELECT  stat_ymd, adid, campaign_id, adgroup_id, platform
    FROM    (
                SELECT  /*+ MAPJOIN(r) */ i.stat_ymd, i.adid, i.campaign_id, i.adgroup_id, r.platform, r.is_paid
                        ,ROW_NUMBER() OVER (PARTITION BY i.stat_ymd, i.adid ORDER BY r.priority, r.rule_id) AS rn
                FROM    inst_raw i
                JOIN    rules_app r ON i.network LIKE r.network_pattern
            ) t
    WHERE   rn = 1 AND is_paid = 'Y'
)
,inst_keyed AS
(
    SELECT  m.stat_ymd, 'APP' AS source_end, m.ad_platform, m.campaign_id, m.adgroup_id
            ,NVL(d.dom_country, '未知') AS country
            ,COUNT(DISTINCT m.adid)     AS install_cnt
    FROM    (
                SELECT  stat_ymd, adid, campaign_id, adgroup_id
                        ,CASE platform
                              WHEN '谷歌' THEN 'google' WHEN 'Youtube' THEN 'google' WHEN 'Bing' THEN 'bing' WHEN 'Yahoo' THEN 'yahoo'
                              WHEN 'Yandex' THEN 'yandex' WHEN 'Naver' THEN 'naver' WHEN 'Meta' THEN 'meta' WHEN 'TK' THEN 'tiktok'
                              WHEN 'Apple' THEN 'asa' WHEN 'Appier' THEN 'appier' WHEN 'MTG' THEN 'mtg' WHEN 'X' THEN 'x'
                              WHEN 'Reddit' THEN 'reddit' WHEN 'Linkedin' THEN 'linkedin' WHEN 'Snapchat' THEN 'snapchat' WHEN 'Kwai' THEN 'kwai'
                              ELSE CAST(NULL AS STRING) END AS ad_platform
                FROM    inst_m
            ) m
    LEFT JOIN cost_dom d
    ON      m.stat_ymd = d.stat_ymd AND d.source_end = 'APP' AND m.ad_platform = d.ad_platform
    AND     m.campaign_id = d.campaign_id AND m.adgroup_id = d.adgroup_id
    WHERE   m.ad_platform IS NOT NULL
    GROUP BY m.stat_ymd, m.ad_platform, m.campaign_id, m.adgroup_id, NVL(d.dom_country, '未知')
)
-- 名字唯一化：同一 (ad_platform, id) 全表只给一个名字，取花费侧最近日期的
,name_campaign AS
(
    SELECT  ad_platform, campaign_id, campaign_name
    FROM    (
                SELECT  ad_platform, campaign_id, campaign_name
                        ,ROW_NUMBER() OVER (PARTITION BY ad_platform, campaign_id ORDER BY stat_ymd DESC, campaign_name) AS rn
                FROM    cost
                WHERE   campaign_name IS NOT NULL AND campaign_id <> '未知'
            ) x
    WHERE   rn = 1
)
,name_adgroup AS
(
    SELECT  ad_platform, adgroup_id, adgroup_name
    FROM    (
                SELECT  ad_platform, adgroup_id, adgroup_name
                        ,ROW_NUMBER() OVER (PARTITION BY ad_platform, adgroup_id ORDER BY stat_ymd DESC, adgroup_name) AS rn
                FROM    cost
                WHERE   adgroup_name IS NOT NULL AND adgroup_id <> '未知'
            ) x
    WHERE   rn = 1
)
-- 三侧并键：花费 / cohort / 安装
,keys AS
(
    SELECT stat_ymd AS ymd, source_end, ad_platform, campaign_id, adgroup_id, country
            ,'ALL' AS product_type
            ,'汇总' AS is_first_purchase
    FROM cost
    UNION
    SELECT reg_ymd, source_end, ad_platform, campaign_id, adgroup_id, country
            ,product_type,is_first_purchase
    FROM attr
    UNION
    SELECT stat_ymd, source_end, ad_platform, campaign_id, adgroup_id, country
            ,'ALL' AS product_type
            ,'汇总' AS is_first_purchase
    FROM inst_keyed
)
SELECT  TO_DATE(k.ymd,'yyyymmdd')                                AS stat_date
        ,CURRENT_TIMESTAMP()                                     AS etl_time
        ,k.source_end
        ,k.ad_platform
        ,k.campaign_id
        ,k.adgroup_id
        ,k.country
        ,NVL(nc.campaign_name, '未知')                            AS campaign_name
        ,NVL(ng.adgroup_name, '未知')                             AS adgroup_name
        ,CASE WHEN a.reg_ymd IS NOT NULL AND c.stat_ymd IS NOT NULL THEN 1L
              WHEN a.reg_ymd IS NOT NULL                            THEN 3L
              WHEN c.stat_ymd IS NOT NULL                           THEN 4L
              ELSE 5L END                                        AS match_level
        ,IF(k.product_type = 'ALL', c.impressions, CAST(NULL AS BIGINT)) AS impressions
        ,IF(k.product_type = 'ALL', c.clicks, CAST(NULL AS BIGINT))      AS clicks
        ,IF(k.product_type = 'ALL' AND k.source_end = 'APP', NVL(n.install_cnt, 0L), CAST(NULL AS BIGINT)) AS install_cnt
        ,IF(k.product_type = 'ALL', c.cost_usd, CAST(NULL AS DECIMAL(18,4))) AS cost_usd
        ,IF(k.product_type = 'ALL', COALESCE(a.cohort_user_cnt, 0L), 0L) AS cohort_user_cnt
        ,COALESCE(a.gmv_usd_d0,   CAST(0 AS DECIMAL(18,6)))      AS gmv_usd_d0
        ,COALESCE(a.gmv_usd_d3,   CAST(0 AS DECIMAL(18,6)))      AS gmv_usd_d3
        ,COALESCE(a.gmv_usd_d7,   CAST(0 AS DECIMAL(18,6)))      AS gmv_usd_d7
        ,COALESCE(a.gmv_usd_d14,  CAST(0 AS DECIMAL(18,6)))      AS gmv_usd_d14
        ,COALESCE(a.gmv_usd_d30,  CAST(0 AS DECIMAL(18,6)))      AS gmv_usd_d30
        ,COALESCE(a.gmv_usd_d60,  CAST(0 AS DECIMAL(18,6)))      AS gmv_usd_d60
        ,COALESCE(a.gmv_usd_d90,  CAST(0 AS DECIMAL(18,6)))      AS gmv_usd_d90
        ,COALESCE(a.gmv_usd_d180, CAST(0 AS DECIMAL(18,6)))      AS gmv_usd_d180
        ,k.is_first_purchase                                     AS is_first_purchase
        ,k.product_type                                          AS product_type
        ,k.ymd                                                   AS p_date
FROM    keys k
LEFT JOIN attr a
ON      a.reg_ymd = k.ymd AND a.source_end = k.source_end AND a.ad_platform = k.ad_platform
AND     a.campaign_id = k.campaign_id AND a.adgroup_id = k.adgroup_id AND a.country = k.country
AND     a.product_type = k.product_type
AND     NVL(a.is_first_purchase,'<NULL>') = NVL(k.is_first_purchase,'<NULL>')
LEFT JOIN cost c
ON      c.stat_ymd = k.ymd AND c.source_end = k.source_end AND c.ad_platform = k.ad_platform
AND     c.campaign_id = k.campaign_id AND c.adgroup_id = k.adgroup_id AND c.country = k.country
LEFT JOIN inst_keyed n
ON      n.stat_ymd = k.ymd AND n.source_end = k.source_end AND n.ad_platform = k.ad_platform
AND     n.campaign_id = k.campaign_id AND n.adgroup_id = k.adgroup_id AND n.country = k.country
LEFT JOIN name_campaign nc ON nc.ad_platform = k.ad_platform AND nc.campaign_id = k.campaign_id
LEFT JOIN name_adgroup  ng ON ng.ad_platform = k.ad_platform AND ng.adgroup_id  = k.adgroup_id
;
