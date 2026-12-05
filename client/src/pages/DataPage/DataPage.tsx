import { lazyModule as lazy } from '@/lib/lazy-module';
import { Suspense, useEffect, useMemo, useRef, useState } from 'react';
import { useLocation } from 'react-router-dom';
import { ArrowUpRight, Search, X } from 'lucide-react';
import { getGmvCoverage } from '@/api/dashboard';
import type { DashboardGmvCoverageResponse, Platform } from '@shared/api.interface';
import { PageHeader, PanelState, DataTable, InfoTip } from '@/components/system';
import { money, rate } from '@shared/format';
import './data-page.css';

const SyncControlBar = lazy(() => import('../DashboardPage/SyncControlBar'));

export default function DataPage() {
  const { hash } = useLocation();
  const [data, setData] = useState<DashboardGmvCoverageResponse | null>(null),
    [loading, setLoading] = useState(true),
    [error, setError] = useState(''),
    [revision, setRevision] = useState(0);

  useEffect(() => {
    if (hash.startsWith('#method-')) {
      document.getElementById(hash.slice(1))?.scrollIntoView({ block: 'start' });
    }
  }, [hash, loading]);

  useEffect(() => {
    let live = true;
    setLoading(true);
    setError('');
    void getGmvCoverage()
      .then((value) => {
        if (live) setData(value);
      })
      .catch(() => {
        if (live) setError('覆盖差异读取失败');
      })
      .finally(() => {
        if (live) setLoading(false);
      });
    return () => {
      live = false;
    };
  }, [revision]);

  return (
    <div className="v62-page v62-sheet-page bento-page data-page">
      <div className="bento-card data-hero-card">
        <PageHeader title="数据与口径" />
        <Suspense fallback={<PanelState state="loading" />}>
          <SyncControlBar onSyncSettled={() => setRevision((v) => v + 1)} />
        </Suspense>
      </div>
      <GmvCoverageExplanation
        data={data}
        loading={loading}
        error={error}
        onRetry={() => setRevision((v) => v + 1)}
      />
    </div>
  );
}

const CHAIN_METRIC_DEFINITIONS = [
  {
    label: '主动付费渗透率',
    formula: '主动付费 UV / 注册访问 UV（= 付费墙曝光率 × 付费墙提交率 × 提交支付率）',
  },
  { label: '付费墙曝光率', formula: '付费墙曝光 UV / DAU' },
  { label: '付费墙提交率', formula: '付费墙支付提交 UV / 付费墙曝光 UV' },
  { label: '提交支付率', formula: '支付 UV / 付费墙支付提交 UV' },
  { label: '客单价', formula: '主动付费 GMV / 支付 UV' },
] as const;

const RENEWAL_METRIC_DEFINITIONS = [
  { label: '续订率', formula: '7d 自动扣费续订用户数 / 到期用户数' },
  { label: '续订客单价', formula: '7d 自动扣费金额 / 7d 自动扣费续订用户数' },
] as const;

const NAV_GROUPS: ReadonlyArray<{
  group: string;
  items: ReadonlyArray<{ id: string; label: string; keywords: string }>;
}> = [
  {
    group: '核对与依赖',
    items: [
      { id: 'method-coverage', label: '口径与覆盖差异', keywords: 'GMV 覆盖差异 结果 归因 趋势 未归因' },
      { id: 'method-lineage', label: '图表与数据源', keywords: '血缘 D1 上游 表 数据源' },
      { id: 'method-window', label: '统计窗口', keywords: '业务周 窗口 周六 日均' },
    ],
  },
  {
    group: '业务指标口径',
    items: [
      { id: 'method-active', label: '主动付费', keywords: '主动付费 渗透率 DAU 曝光率 提交率 支付率 客单价 LMDI' },
      { id: 'method-drill', label: '功能与模型归因', keywords: '付费类型 创作模式 创作模型 调用模型 模型成本 注册分层 未归因' },
      { id: 'method-renewal', label: '自动续订', keywords: '自动续订 cohort 到期日 7d 自动扣费 续订率 续订客单价' },
      { id: 'method-ads', label: '付费广告归因', keywords: '广告 投放日 首次访问 首次安装 D0 注册 CAC LTV ROAS T-2' },
      { id: 'method-anomaly', label: 'GMV 异动诊断', keywords: '异动 P95 P5 P05 MAD 中位数 正常区间 红圈 环比 同比 交叉确认' },
      { id: 'method-payment', label: '支付与归因对照', keywords: '付费类型表 大盘 GMV API 续订表 支付链路表 差额' },
      { id: 'method-creative', label: '创作积极性与分层', keywords: '创作 渗透率 任务数 近30日 分层' },
    ],
  },
];

const ALL_NAV_ITEMS = NAV_GROUPS.flatMap((g) => g.items);

function GmvCoverageExplanation({
  data,
  loading,
  error,
  onRetry,
}: {
  data: DashboardGmvCoverageResponse | null;
  loading: boolean;
  error?: string;
  onRetry: () => void;
}) {
  const platformRows = data ? (['web', 'app'] as Platform[]).map((platform) => data.platforms[platform]) : [];
  const [query, setQuery] = useState('');
  const [activeId, setActiveId] = useState<string>('method-coverage');
  const searchRef = useRef<HTMLInputElement | null>(null);
  const normalizedQuery = query.trim().toLocaleLowerCase();

  const matchingIds = useMemo(() => {
    if (!normalizedQuery) return null;
    const matched = new Set<string>();
    for (const item of ALL_NAV_ITEMS) {
      const hay = `${item.label} ${item.keywords}`.toLocaleLowerCase();
      if (hay.includes(normalizedQuery)) matched.add(item.id);
    }
    return matched;
  }, [normalizedQuery]);

  const showSection = (id: string) => !matchingIds || matchingIds.has(id);

  useEffect(() => {
    if (typeof IntersectionObserver === 'undefined') return;
    const sections = ALL_NAV_ITEMS.map((item) => document.getElementById(item.id)).filter(
      (el): el is HTMLElement => Boolean(el),
    );
    if (!sections.length) return;
    const observer = new IntersectionObserver(
      (entries) => {
        const visible = entries
          .filter((entry) => entry.isIntersecting)
          .sort((a, b) => a.boundingClientRect.top - b.boundingClientRect.top)[0];
        if (visible?.target.id) setActiveId(visible.target.id);
      },
      { rootMargin: '-12% 0px -70% 0px', threshold: 0 },
    );
    sections.forEach((section) => observer.observe(section));
    return () => observer.disconnect();
  }, [matchingIds]);

  const visibleCount = matchingIds ? matchingIds.size : ALL_NAV_ITEMS.length;

  return (
    <>
      <section id="method-coverage" className="bento-card data-coverage-band" aria-label="口径总览与 GMV 覆盖差异">
        <div className="data-coverage-summary">
          <h2>同名 GMV 对应三种口径</h2>
          <p className="data-coverage-lead">
            付费类型、支付链路与 GMV 趋势回答的问题不同，不可直接相加或互相替换。
          </p>
          <dl className="data-caliber-list">
            <div>
              <dt>
                结果口径<span>付费类型表</span>
              </dt>
              <dd>直接汇总支付结果，回答实际收到了多少 GMV，作为结果核对基准。</dd>
            </div>
            <div>
              <dt>
                归因口径<span>链路归因表</span>
              </dt>
              <dd>按 DAU、曝光、提交、支付的时间顺序串联；未串联部分保留为未归因差额，不强行分摊。</dd>
            </div>
            <div>
              <dt>
                趋势口径<span>GMV 趋势</span>
              </dt>
              <dd>按独立趋势窗口汇总，自动续订按支付日期观察变化。</dd>
            </div>
          </dl>
        </div>
        <div className="data-coverage-table-col">
          <div className="data-coverage-table-head">
            <h2>GMV 覆盖差异</h2>
            <span>近 4 完整业务周日均 · USD</span>
          </div>
          {loading ? (
            <PanelState state="loading" />
          ) : error ? (
            <PanelState state="error" reason={`口径差异暂时无法读取：${error}`} onRetry={onRetry} />
          ) : platformRows.length === 0 ? (
            <PanelState state="empty" reason="暂无最近四个共同业务周数据" />
          ) : (
            <DataTable
              rows={platformRows.map((row) => ({ ...row, id: row.platform }))}
              columns={[
                {
                  key: 'platform',
                  header: '端',
                  weight: 0.65,
                  minWidth: 64,
                  render: (r) => (r.platform === 'web' ? 'Web' : 'App'),
                },
                {
                  key: 'pay',
                  header: '支付结果 · USD',
                  numeric: true,
                  weight: 1.15,
                  minWidth: 112,
                  render: (r) => money(r.payTypeDailyAvg),
                },
                {
                  key: 'chain',
                  header: '链路 · USD',
                  numeric: true,
                  weight: 1.05,
                  minWidth: 100,
                  render: (r) => money(r.chainDailyAvg),
                },
                {
                  key: 'residual',
                  header: '未归因差额',
                  numeric: true,
                  weight: 1.0,
                  minWidth: 96,
                  render: (r) => money(r.unattributedDailyAvg),
                },
                {
                  key: 'share',
                  header: (
                    <span>
                      未归因占比
                      <InfoTip>
                        最近四个完整业务周的水平差额 ÷ 支付结果 GMV，仅用于查看覆盖情况。
                        支付链路的因子贡献度以链路表 GMV 净变化为分母，未归因差额不参与计算。
                      </InfoTip>
                    </span>
                  ),
                  numeric: true,
                  weight: 1.05,
                  minWidth: 104,
                  render: (r) => rate(r.unattributedRate),
                },
              ]}
            />
          )}
          <p className="data-coverage-footnote">
            未归因差额 = 支付结果 GMV − 链路 GMV，仅用于核对覆盖范围，不参与链路贡献度计算。
          </p>
        </div>
      </section>

      <article className="dashboard-methodology bento-card">
        <aside className="dashboard-methodology-rail">
          <div className="data-rail-search">
            <Search size={14} className="data-rail-search-icon" aria-hidden="true" />
            <input
              ref={searchRef}
              type="text"
              aria-label="筛选口径章节"
              placeholder="筛选口径章节…"
              value={query}
              onChange={(event) => setQuery(event.target.value)}
              onKeyDown={(event) => {
                if (event.key === 'Escape' && query) {
                  event.preventDefault();
                  setQuery('');
                }
              }}
            />
            {query && (
              <button
                type="button"
                className="data-rail-search-clear"
                aria-label="清除筛选"
                onClick={() => {
                  setQuery('');
                  searchRef.current?.focus();
                }}
              >
                <X size={13} aria-hidden="true" />
              </button>
            )}
          </div>
          <nav aria-label="数据口径目录">
            {NAV_GROUPS.map((group) => {
              const items = group.items.filter((item) => showSection(item.id));
              if (!items.length) return null;
              return (
                <div key={group.group} className="data-rail-group">
                  <span className="data-rail-group-title">{group.group}</span>
                  {items.map((item) => (
                    <a
                      key={item.id}
                      href={`#${item.id}`}
                      data-active={activeId === item.id || undefined}
                      onClick={() => setActiveId(item.id)}
                    >
                      {item.label}
                    </a>
                  ))}
                </div>
              );
            })}
          </nav>
        </aside>

        <div className="dashboard-methodology-body">
          {visibleCount === 0 ? (
            <div className="data-search-empty">
              <PanelState state="empty" reason={`未找到与「${query}」匹配的口径章节`} />
              <button type="button" className="v62-button" onClick={() => setQuery('')}>
                查看全部口径
              </button>
            </div>
          ) : (
            <>
              {showSection('method-lineage') && (
                <section id="method-lineage" className="dashboard-methodology-section dashboard-methodology-section-first">
                  <div className="data-section-head">
                    <h2>图表与数据源</h2>
                    <a className="data-inline-link" href="/data-lineage.html" target="_blank" rel="noreferrer">
                      查看完整血缘图
                      <ArrowUpRight size={14} aria-hidden="true" />
                    </a>
                  </div>
                  <p>
                    看板读取 D1 同步表，按页面所选端口、日期与业务周聚合；血缘图展示实际依赖，源表缺失或对账未通过时不推定缺失维度。
                  </p>
                  <div className="data-lineage-frame">
                    <iframe
                      className="dashboard-lineage-viewer"
                      src="/data-lineage.html"
                      title="交互式数据血缘：上游表、D1 与看板依赖"
                      loading="lazy"
                    />
                  </div>
                </section>
              )}

              {showSection('method-window') && (
                <section id="method-window" className="dashboard-methodology-section">
                  <h2>统计窗口</h2>
                  <dl className="dashboard-methodology-definitions">
                    <div>
                      <dt>业务周比较</dt>
                      <dd>付费类型、支付链路和创作分层按各分析页业务周选择器（周六至周五）对比；两期按相同业务日对齐取日均。</dd>
                    </div>
                    <div>
                      <dt>趋势与覆盖</dt>
                      <dd>GMV 趋势使用独立趋势窗口；覆盖差异取最近四个完整业务周，每周先计算日均再比较覆盖范围。</dd>
                    </div>
                  </dl>
                </section>
              )}

              {showSection('method-active') && (
                <section id="method-active" className="dashboard-methodology-section">
                  <h2>主动付费 GMV</h2>
                  <p>
                    付费类型页的主动付费 GMV 来自支付结果汇总；支付链路页的过程指标来自链路归因表。链路页贡献度只在链路口径内计算，不替代支付结果总额。
                  </p>
                  <p className="dashboard-methodology-formula">
                    主动付费 GMV = DAU × 主动付费渗透率（曝光率 × 提交率 × 支付率）× 客单价
                  </p>
                  <dl className="dashboard-methodology-definitions is-formula">
                    {CHAIN_METRIC_DEFINITIONS.map((item) => (
                      <div key={item.label}>
                        <dt>{item.label}</dt>
                        <dd>{item.formula}</dd>
                      </div>
                    ))}
                  </dl>
                </section>
              )}

              {showSection('method-drill') && (
                <section id="method-drill" className="dashboard-methodology-section">
                  <h2>付费类型：功能、模型与注册分层</h2>
                  <p>
                    大盘汇总、创作模式、创作模型、调用模型是同一支付结果的不同观察维度，分别读取对应归因模式，不能相加；每种视角均可按「全部收入、主动付费、自动续订、API 收入」筛选。
                  </p>
                  <dl className="dashboard-methodology-definitions">
                    <div>
                      <dt>当前数据来源</dt>
                      <dd>
                        读取 <code>ads_pollo_transaction_gmv_attribution_daily_dip</code>：金额取{' '}
                        <code>allocated_gmv_usd</code>，归因名称取 <code>attribution_name</code>
                        。金额已由上游分配，看板按日期、支付端、收入类型与所选维度直接汇总。
                      </dd>
                    </div>
                    <div>
                      <dt>四种归因视角</dt>
                      <dd>
                        大盘汇总读取 <code>NONE</code>（付费类型）；创作模式读取 <code>CREATION_MODE</code>
                        ；创作模型读取 <code>MODEL</code>；调用模型读取 <code>ACTUAL_MODEL</code>{' '}
                        并可继续按渠道商、厂商查看。不可据名称推断用户当天只有一次创作或一笔支付。
                      </dd>
                    </div>
                    <div>
                      <dt>日均与贡献度</dt>
                      <dd>
                        业务周按两期相同业务日对齐计算日均。贡献度 = 该项日均变化 ÷ 当前所选范围日均净变化。完整列表含「未归因」合计约 100%；正负可抵消，净变化为零时不计算。
                      </dd>
                    </div>
                    <div>
                      <dt>未归因与模型成本</dt>
                      <dd>
                        「未归因」保留上游未分配金额，不按 0 处理也不剔除。模型成本读取{' '}
                        <code>MODEL / ACTUAL_MODEL</code> 全量创作成本汇总行，不按收入筛选强行缩放，亦不重复计入 GMV。
                      </dd>
                    </div>
                    <div>
                      <dt>支付结果注册分层</dt>
                      <dd>
                        大盘汇总抽屉从订单侧读取 SKU、注册新老、国家层级与注册端，按日对账展示。新用户为业务周内注册，老用户为业务周前注册，缺失保留「未知」；子项分母为当前父项日均净变化。
                      </dd>
                    </div>
                    <div>
                      <dt>历史边界与搜索</dt>
                      <dd>
                        2026 年 1—9 月保留旧版大盘与创作模式（「历史口径」），创作模型与调用模型自 2026 年 10 月起提供，缺失不补零。搜索仅过滤展示行，不改变贡献度分母。
                      </dd>
                    </div>
                  </dl>
                </section>
              )}

              {showSection('method-renewal') && (
                <section id="method-renewal" className="dashboard-methodology-section">
                  <h2>自动续订 GMV</h2>
                  <p>
                    付费类型页与 GMV 趋势按支付日期统计实际续费收入；续订链路按到期日 cohort 归组，统一取 7d 自动扣费指标。整体人数取去重汇总，套餐人数不可直接累加；新口径自 2026 年 5 月 26 日起覆盖，更早日期不补零，最近日期随后续扣费滚动更新。
                  </p>
                  <p className="dashboard-methodology-formula">续订 GMV = 到期用户数 × 续订率 × 续订客单价</p>
                  <dl className="dashboard-methodology-definitions is-formula">
                    {RENEWAL_METRIC_DEFINITIONS.map((item) => (
                      <div key={item.label}>
                        <dt>{item.label}</dt>
                        <dd>{item.formula}</dd>
                      </div>
                    ))}
                  </dl>
                </section>
              )}

              {showSection('method-ads') && (
                <section id="method-ads" className="dashboard-methodology-section">
                  <h2>付费广告：投放日归因</h2>
                  <dl className="dashboard-methodology-definitions">
                    <div>
                      <dt>归因来源</dt>
                      <dd>
                        来源为 <code>ads_pollo_ad_attribution_delivery_daily_hip</code>
                        。Web 按首次访问日归因（无法回连时回退注册日），App 按首次安装日归因；消耗、展示与点击按广告账户自然日统计。
                      </dd>
                    </div>
                    <div>
                      <dt>注册与回收口径</dt>
                      <dd>
                        注册分母固定为该投放日 D0 注册人数；CAC = 投放成本 ÷ D0 注册人数，LTV = 投放日起累计 GMV ÷ 同一 D0 注册人数。广告完整日期暂取北京时间 T-2，未成熟回收窗口留空。
                      </dd>
                    </div>
                  </dl>
                </section>
              )}

              {showSection('method-anomaly') && (
                <section id="method-anomaly" className="dashboard-methodology-section">
                  <h2>GMV 异动诊断</h2>
                  <p>
                    大盘、Web、App 各自独立监测支付结果总 GMV（含主动付费、自动续订和 API；子项用于解释，不独立触发）。使用动态分布阈值与同星期正常区间交叉确认，10% 仅为最低门槛。
                  </p>
                  <div className="data-rule-strip" aria-label="异动阈值规则速览">
                    <div>
                      <span>上涨候选</span>
                      <strong>≥ max(P95, +10%)</strong>
                    </div>
                    <div>
                      <span>下降候选</span>
                      <strong>≤ min(P5, −10%)</strong>
                    </div>
                    <div>
                      <span>同星期正常区间</span>
                      <strong>中位数 ± max(10%, 3×1.4826×MAD)</strong>
                    </div>
                  </div>
                  <dl className="dashboard-methodology-definitions">
                    <div>
                      <dt>历史基准窗口</dt>
                      <dd>
                        各端分别取目标业务周前最近 12 个完整业务周（周六至周五）每日 GMV，计算「较前一日（当日÷前日−1）」与「较上周同日（当日÷7天前−1）」两套滚动 P5/P95 阈值，各端各方向可不同。
                      </dd>
                    </div>
                    <div>
                      <dt>交叉确认规则</dt>
                      <dd>
                        单项超阈值仅为候选。较上周同日超阈值且同向偏离前 4 个同星期日正常区间（至少 3 次有效值，目标日及未来不参与拟合）才确认异常；仅环比超阈值时，还须上周同日同向变化 ≥ 10% 且同向偏离正常区间。
                      </dd>
                    </div>
                    <div>
                      <dt>不认定异常边界</dt>
                      <dd>
                        前日高基数回落、前日低基数回升、仅有单基线支持的变化只作核验线索；相反方向不混为同一项诊断。日历红圈、异动列表与自动日诊断统一按当前规则重算，旧报告不作为当前证据。
                      </dd>
                    </div>
                    <div>
                      <dt>缺失与端隔离</dt>
                      <dd>
                        红圈与线索严格按当前所选端展示，大盘异动不标到 Web/App。缺失日不补零，有效完整周不足 12 周或样本不足 8 个时保持等待状态，不将缺失判为无异动。
                      </dd>
                    </div>
                  </dl>
                </section>
              )}

              {showSection('method-payment') && (
                <section id="method-payment" className="dashboard-methodology-section">
                  <h2>支付结果与链路归因对照</h2>
                  <dl className="dashboard-methodology-definitions">
                    <div>
                      <dt>付费类型表</dt>
                      <dd>主动付费直接汇总支付结果；自动续订按支付日期汇总当日实际发生的续费 GMV。</dd>
                    </div>
                    <div>
                      <dt>大盘 GMV</dt>
                      <dd>包含主动付费、自动续订和 API 收入；API 单独列项，不纳入主动付费链路归因。</dd>
                    </div>
                    <div>
                      <dt>续订表</dt>
                      <dd>以到期用户为 cohort 观察后续续费与金额，不按续费支付日重新归组。</dd>
                    </div>
                    <div>
                      <dt>支付链路表</dt>
                      <dd>主动付费从 DAU 出发，按访问、曝光、提交、支付的时间戳顺序归因；自动续订沿用到期 cohort。</dd>
                    </div>
                    <div>
                      <dt>差额含义</dt>
                      <dd>支付结果中未能被对应行为链路串联的部分，保留在结果口径中，不强行分配给某个驱动因子。</dd>
                    </div>
                  </dl>
                </section>
              )}

              {showSection('method-creative') && (
                <section id="method-creative" className="dashboard-methodology-section">
                  <h2>创作积极性与分层</h2>
                  <dl className="dashboard-methodology-definitions">
                    <div>
                      <dt>创作积极性</dt>
                      <dd>创作 UV、任务数按业务日均展示，渗透率为创作 UV ÷ 活跃 UV，不计算贡献度。</dd>
                    </div>
                    <div>
                      <dt>创作分层</dt>
                      <dd>
                        支付链路按统计日前 30 日有效创作任务数逐日划分；创作积极性侧证按原业务周窗口划分。「近30日无创作用户」仅表示对应历史窗口内创作次数为 0，基准期与分析期各自独立划分。
                      </dd>
                    </div>
                  </dl>
                </section>
              )}
            </>
          )}
        </div>
      </article>
    </>
  );
}
