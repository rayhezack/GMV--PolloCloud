import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import ts from 'typescript';
import { paymentDayComparison } from './detail-comparison.ts';
import { buildPaymentView } from './payment-analysis.data.ts';

const source = readFileSync(new URL('./PaymentAnalysis.tsx', import.meta.url), 'utf8');
const ast = ts.createSourceFile('PaymentAnalysis.tsx', source, ts.ScriptTarget.Latest, true, ts.ScriptKind.TSX);
const body = ast.statements.find(
  (node) => ts.isFunctionDeclaration(node) && node.name?.text === 'PaymentAnalysis',
).body;
const effect = body.statements.find(
  (node) =>
    ts.isExpressionStatement(node) &&
    ts.isCallExpression(node.expression) &&
    node.expression.expression.getText(ast) === 'useEffect' &&
    node.expression.arguments[0].getText(ast).includes('setTableDayResult'),
);
const code = ts.transpileModule(effect.expression.arguments[0].getText(ast), {
  compilerOptions: { target: ts.ScriptTarget.ES2022 },
}).outputText;
const date = '2026-11-04',
  baseline = '2026-10-28';
const fixture = {
  comparison: {
    analysisPeriod: '2026-10-31',
    baselinePeriod: '2026-10-24',
    analysisPeriodDays: 5,
    baselinePeriodDays: 5,
  },
  costAvailable: true,
  revenues: [
    [baseline, 'a', 100, 10],
    [baseline, 'b', 200, 20],
    [date, 'a', 150, 20],
    [date, 'b', 180, 25],
    ['2026-11-03', 'a', 9000, 900],
  ].map(([period, key, gmvUsd, orderCount]) => ({
    period,
    weekStart: period,
    payType: key,
    attributionName: key,
    actualSupplier: key,
    payCategory: 'ACTIVE_PAYMENT',
    gmvUsd,
    orderCount,
  })),
  costs: [
    [baseline, 'a', 20],
    [date, 'a', 40],
  ].map(([period, attributionName, modelCostUsd]) => ({ period, weekStart: period, attributionName, modelCostUsd })),
};

async function load(mode, { fail = false, cancel = false } = {}) {
  const requests = [],
    states = [];
  const context = {
    tableDay: date,
    tableDayKey: mode,
    platform: 'web',
    deviceType: undefined,
    mode,
    refreshToken: 0,
    retry: 0,
    shiftDay: () => baseline,
    paymentDayComparison,
    getPaymentAnalysis: async (params) => {
      requests.push(params);
      if (fail) throw new Error('offline');
      return fixture;
    },
    setTableDayResult: (result) => states.push(result),
  };
  const cleanup = new Function(...Object.keys(context), `return (${code.replace(/;\s*$/, '')})();`)(
    ...Object.values(context),
  );
  if (cancel) cleanup();
  await new Promise((resolve) => setImmediate(resolve));
  return { requests, states };
}

for (const mode of ['NONE', 'CREATION_MODE', 'MODEL', 'ACTUAL_MODEL']) {
  test(`${mode}: main table requests exact days and calculates daily contributions with its own denominator`, async () => {
    const { requests, states } = await load(mode);
    assert.equal(requests[0].mode, 'day');
    assert.equal(requests[0].attributionType, mode);
    assert.equal(requests[0].analysisPeriod, date);
    assert.equal(requests[0].baselinePeriod, baseline);
    const view = buildPaymentView(states[0].data, 'ALL', mode === 'NONE' ? 'payType' : 'attributionName');
    assert.equal(view.total.gmv, 330);
    assert.equal(view.total.baseline, 300);
    assert.equal(view.total.change, 30);
    assert.equal(view.items.find((item) => item.key === 'a').contribution, 50 / 30);
    assert.ok(Math.abs(view.items.reduce((sum, row) => sum + row.contribution, 0) - 1) < 1e-12);
    if (mode !== 'NONE') assert.equal(view.items.find((item) => item.key === 'a').cost, 40);
  });
}

test('daily order metric and alternate grouping use the same exact dates', async () => {
  const { states } = await load('NONE');
  const view = buildPaymentView(states[0].data, 'ACTIVE_PAYMENT', 'payType', undefined, 'orders');
  assert.equal(view.total.gmv, 45);
  assert.equal(view.total.baseline, 30);
  assert.equal(view.items.find((row) => row.key === 'a').contribution, 10 / 15);
  assert.equal(buildPaymentView(states[0].data, 'ALL', 'actualSupplier').total.gmv, 330);
});

test('stale day responses cannot overwrite a newer selection; failures surface as errors', async () => {
  assert.deepEqual((await load('NONE', { cancel: true })).states, []);
  assert.equal((await load('NONE', { fail: true })).states[0].error, '单日归因读取失败');
});

test('activating an already selected final chart point still dispatches once; selecting never happens on hover', () => {
  const text = readFileSync(new URL('../investment-performance-chart.tsx', import.meta.url), 'utf8');
  const chartAst = ts.createSourceFile('chart.tsx', text, ts.ScriptTarget.Latest, true, ts.ScriptKind.TSX);
  const chartBody = chartAst.statements.find(
    (node) => ts.isFunctionDeclaration(node) && node.name?.text === 'InvestmentPerformanceChart',
  ).body;
  const declaration = chartBody.statements
    .flatMap((node) => (ts.isVariableStatement(node) ? [...node.declarationList.declarations] : []))
    .find((node) => node.name.getText(chartAst) === 'select');
  const js = ts.transpileModule(declaration.initializer.getText(chartAst), {
    compilerOptions: { target: ts.ScriptTarget.ES2022 },
  }).outputText;
  const calls = [],
    data = [{ date }];
  new Function('n', 'setIndex', 'onPointActivate', 'data', `return (${js.replace(/;\s*$/, '')})(0);`)(
    1,
    () => {},
    (i, p) => calls.push(p.date),
    data,
  );
  assert.deepEqual(calls, [date]);
  assert.match(text, /onPointerMove=\{\(event\) => setHovered\(indexAt\(event\)\)\}/);
});
