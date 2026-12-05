import { RefreshButton } from '@/components/system/RefreshButton';
import ChainDiagnostics from '@/components/v62/ChainDiagnostics';
import { PageHeader, PanelState } from '@/components/system';
import LmdiTable from './LmdiTable';
import { ChainDetails } from './ChainDetails';
import { PopulationPicker } from './PopulationPicker';
import './chain.css';
import { useEffect, useMemo, useRef, useState } from 'react';
import { Link, useLocation, useSearchParams } from 'react-router-dom';
import { getChainComparison, type ChainComparison } from '@/api/chain-comparison';
import { useDataCoverage } from '@/components/system/useDataCoverage';
import { getBusinessWeekStart } from '@shared/business-week';
import { preferredFactor } from '@shared/chain-comparison';
import { PAYMENT_PENETRATION_KEY, paymentPenetrationFactor } from '@shared/chain-penetration';
import { Segment, exportCsv } from '@/components/v62/primitives';
import PlatformSelect from '@/components/v62/PlatformSelect';
import ComparisonPicker from '@/components/v62/ComparisonPicker';
import { FactorTrend } from './FactorTrend';
import { shiftDay } from '@/components/v62/trend-data';
import { chainTrendBuckets } from './chain-trend';
import { WorkbenchIcon } from '@/components/icons/WorkbenchIcon';

const valid = (value: string | null): value is string =>
  Boolean(
    value &&
    /^\d{4}-\d{2}-\d{2}$/.test(value) &&
    !Number.isNaN(Date.parse(value)) &&
    new Date(value).toISOString().slice(0, 10) === value,
  );
export default function ChainPage() {
  const [params, setParams] = useSearchParams();
  const [detailsOpen, setDetailsOpen] = useState(false);
  const update = (values: Record<string, string | null>) =>
    setParams(
      (current) => {
        const next = new URLSearchParams(current);
        Object.entries(values).forEach(([key, value]) => (value == null ? next.delete(key) : next.set(key, value)));
        return next;
      },
      { replace: true },
    );
  const mode = params.get('mode') === 'day' ? 'day' : 'week';
  const chainType = params.get('chainType') === 'renewal' ? 'renewal' : 'active';
  const lifecycle = params.get('lifecycle') || undefined;
  const creationTier = lifecycle ? params.get('creationTier') || undefined : undefined;
  const countryTier = lifecycle ? params.get('countryTier') || undefined : undefined;
  const populationDimension = params.get('populationDimension') === 'country' ? 'country' : 'creation';
  const planTier = params.get('planTier') || undefined;
  const platform = params.get('platform') === 'web' ? 'web' : params.get('platform') === 'app' ? 'app' : 'all';
  const deviceType =
    platform === 'app' && ['ios', 'android'].includes(params.get('deviceType') || '')
      ? (params.get('deviceType') as 'ios' | 'android')
      : undefined;
  const [revision, setRevision] = useState(0);
  const {
    coverage,
    loading: coverageLoading,
    error: coverageError,
  } = useDataCoverage(chainType === 'renewal' ? 'renewal' : 'chain', platform, deviceType, revision);
  const latest = coverage?.endDate || '';
  const fallback = latest && (mode === 'week' ? getBusinessWeekStart(latest) : latest);
  const analysisKey = mode === 'day' ? 'analysisDate' : 'analysisWeek',
    baselineKey = mode === 'day' ? 'baselineDate' : 'baselineWeek';
  const analysis = valid(params.get(analysisKey))
    ? mode === 'week'
      ? getBusinessWeekStart(params.get(analysisKey)!)
      : params.get(analysisKey)!
    : fallback;
  const baseline = valid(params.get(baselineKey))
    ? mode === 'week'
      ? getBusinessWeekStart(params.get(baselineKey)!)
      : params.get(baselineKey)!
    : analysis
      ? shiftDay(analysis, -7)
      : '';
  const [data, setData] = useState<ChainComparison | null>(null),
    [error, setError] = useState(''),
    [loading, setLoading] = useState(false);
  const [granularity, setGranularity] = useState<'day' | 'week' | 'month'>('day');
  useEffect(() => {
    if (!analysis || !baseline) return;
    let live = true;
    setLoading(true);
    setError('');
    void getChainComparison({
      platform,
      deviceType,
      mode,
      chainType,
      analysis,
      baseline,
      revision,
      populationDimension,
      lifecycle,
      creationTier,
      countryTier,
      planTier,
    })
      .then((result) => {
        if (live) setData(result);
      })
      .catch((cause) => {
        if (live) setError(cause?.message || '链路读取失败');
      })
      .finally(() => {
        if (live) setLoading(false);
      });
    return () => {
      live = false;
    };
  }, [
    platform,
    deviceType,
    mode,
    chainType,
    analysis,
    baseline,
    revision,
    lifecycle,
    creationTier,
    countryTier,
    planTier,
  ]);
  const penetration =
    data && chainType === 'active'
      ? (data.penetration ?? paymentPenetrationFactor(data.factors, data.total?.delta))
      : null;
  const requestedFactor = params.get('factor');
  const factor = data
    ? requestedFactor === PAYMENT_PENETRATION_KEY && penetration
      ? penetration
      : preferredFactor(data.factors, requestedFactor)
    : undefined;
  const location = useLocation();
  const locatedRequest = useRef('');
  useEffect(() => {
    if (loading || !data?.ready || location.hash !== '#chain-factors' || locatedRequest.current === location.key)
      return;
    const panel = document.getElementById('chain-factors');
    if (!panel) return;
    locatedRequest.current = location.key;
    panel.scrollIntoView({ block: 'start', behavior: 'instant' });
    panel.querySelector<HTMLButtonElement>('.chain-factor[data-selected="true"]')?.focus({ preventScroll: true });
  }, [data, loading, location.hash, location.key]);
  const trendEnd = analysis ? (mode === 'week' ? [shiftDay(analysis, 6), latest || analysis].sort()[0] : analysis) : '';
  const trend = useMemo(
    () =>
      factor && data && analysis && baseline && trendEnd
        ? chainTrendBuckets(
            data.trend,
            factor.key,
            [shiftDay(analysis, -29), baseline].sort()[0],
            trendEnd,
            granularity,
          )
        : [],
    [data, factor, analysis, baseline, trendEnd, granularity],
  );
  const choose = (key: string) => {
    update({ factor: key });
  };
  const exportRows = () => {
    if (!data) return;
    const scope = lifecycle
      ? (lifecycle === 'NEW' ? '新用户' : lifecycle === 'OLD' ? '老用户' : '注册未记录') +
        (creationTier ? ` / ${creationTier}` : countryTier ? ` / ${countryTier}` : '')
      : planTier || '全部';
    const exportedFactors =
      chainType === 'active' && penetration
        ? [
            ...data.factors.slice(0, 1).map((item) => ({ tier: '因子', item })),
            { tier: '汇总因子（三率合计，不重复累计）', item: penetration },
            ...data.factors.slice(1).map((item) => ({ tier: '因子', item })),
          ]
        : data.factors.map((item) => ({ tier: '因子', item }));
    exportCsv(`Pollo-chain-${analysis}.csv`, [
      ['分析对象', '层级', '指标', '基准', '分析', 'GMV 贡献', '贡献度'],
      [
        scope,
        '总计',
        '链路 GMV',
        data.total?.baseline,
        data.total?.current,
        data.total?.delta,
        data.total?.delta ? 1 : null,
      ],
      ...exportedFactors.map(({ tier, item }) => [
        scope,
        tier,
        item.label,
        item.baseline,
        item.current,
        item.effect,
        item.contribution,
      ]),
      ...(data.residual
        ? [[scope, '覆盖参考', '未归因差额', data.residual.baseline, data.residual.current, null, null]]
        : []),
    ]);
  };
  const pageHeader = (
    <PageHeader
      title="支付链路"
      tools={
        <>
          <div className="chain-date-tools">
            <Segment
              label="对比方式"
              value={mode}
              onChange={(value) => update({ mode: value, factor: null, selectedDay: null })}
              items={[
                { value: 'week', label: '业务周对比' },
                { value: 'day', label: '单日对比' },
              ]}
            />
            {analysis && (
              <ComparisonPicker
                compactDay
                ordered
                baseline={baseline}
                analysis={analysis}
                maxDate={latest}
                mode={mode}
                onChange={(dates) =>
                  update({ [analysisKey]: dates.analysis, [baselineKey]: dates.baseline, selectedDay: null })
                }
              />
            )}
          </div>
          <PlatformSelect value={platform} onChange={(value) => update({ platform: value })} />
          <RefreshButton
            loading={loading || coverageLoading}
            onRefresh={() => {
              setLoading(true);
              setRevision((n) => n + 1);
            }}
            label="刷新链路"
          />
          <Link className="v62-button" to={`/report?platform=${platform === 'all' ? 'web' : platform}`}>
            <WorkbenchIcon name="file-chart" />
            诊断报告
          </Link>
        </>
      }
    />
  );
  return (
    <div
      className="v62-page v62-sheet-page bento-page chain-page"
      aria-busy={loading || coverageLoading}
      data-dashboard-ready={!coverageLoading && !loading && Boolean(data?.ready) && !error && !coverageError}
    >
      {(coverageLoading || loading) && !data ? (
        <div className="bento-card">
          {pageHeader}
          <PanelState state="loading" />
        </div>
      ) : (error || coverageError) && !data ? (
        <div className="bento-card">
          {pageHeader}
          <PanelState state="error" reason={error || coverageError} onRetry={() => setRevision((n) => n + 1)} />
        </div>
      ) : !data?.ready ? (
        <div className="bento-card">
          {pageHeader}
          <div className="chain-empty-tools">
            <Segment
              label="链路类型"
              variant="editorial"
              value={chainType}
              onChange={(value) => update({ chainType: value, factor: null })}
              items={[
                { value: 'active', label: '主动付费' },
                { value: 'renewal', label: '自动续订' },
              ]}
            />
          </div>
          <PanelState state="empty" reason={data?.reason || '该日链路表或支付结果未被本地快照覆盖'} />
        </div>
      ) : (
        <>
          <div className="bento-card chain-hero-card">
            {pageHeader}
            <span className="sys-sync-beam" data-active={loading || undefined} aria-hidden="true" />
            {error && (
              <div className="chain-refresh-status is-error" role="alert">
                更新失败，仍显示上次结果：{error}
              </div>
            )}
            <div className="chain-scope-toolbar">
              <Segment
                label="链路类型"
                variant="editorial"
                value={chainType}
                onChange={(value) =>
                  update({ chainType: value, lifecycle: null, creationTier: null, planTier: null, factor: null })
                }
                items={[
                  { value: 'active', label: '主动付费' },
                  { value: 'renewal', label: '自动续订' },
                ]}
              />
            </div>
            <PopulationPicker
              data={data}
              populationDimension={populationDimension}
              onDimensionChange={(value) =>
                update({
                  populationDimension: value,
                  creationTier: null,
                  countryTier: null,
                  lifecycle: null,
                  selectedDay: null,
                })
              }
              onSelect={(scope) =>
                update({
                  lifecycle: scope.lifecycle || null,
                  creationTier: scope.creationTier || null,
                  countryTier: scope.countryTier || null,
                  planTier: scope.planTier || null,
                  selectedDay: null,
                })
              }
            />
          </div>
          <div className="chain-workspace" id="chain-factors">
            <LmdiTable data={data} factor={factor} onChoose={choose} onExport={() => setDetailsOpen(true)} />
            <FactorTrend
              factor={factor}
              chainType={chainType}
              buckets={trend}
              selectedDay={params.get('selectedDay') || analysis}
              onSelect={(date) => update({ selectedDay: date })}
              granularity={granularity}
              onGranularityChange={setGranularity}
            />
            {chainType === 'active' && (
              <ChainDiagnostics
                mode={mode}
                factorKey={factor?.key || 'activeUv'}
                platform={platform}
                deviceType={deviceType}
                baseline={baseline}
                analysis={analysis}
                revision={revision}
                lifecycle={lifecycle}
                creationTier={creationTier}
                countryTier={countryTier}
              />
            )}
          </div>
          <ChainDetails data={data} open={detailsOpen} onOpenChange={setDetailsOpen} onExport={exportRows} />
        </>
      )}
    </div>
  );
}
