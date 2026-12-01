import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import ts from 'typescript';

const source = readFileSync(new URL('./PaymentAnalysis.tsx', import.meta.url), 'utf8');
const ast = ts.createSourceFile('PaymentAnalysis.tsx', source, ts.ScriptTarget.Latest, true, ts.ScriptKind.TSX);
const component = ast.statements.find(
  (node) => ts.isFunctionDeclaration(node) && node.name?.text === 'PaymentAnalysis',
);
const effect = component.body.statements.find(
  (node) =>
    ts.isExpressionStatement(node) &&
    ts.isCallExpression(node.expression) &&
    node.expression.expression.getText(ast) === 'useEffect' &&
    node.expression.arguments[0].getText(ast).includes('setCostHistory'),
);
const code = ts.transpileModule(effect.expression.arguments[0].getText(ast), {
  compilerOptions: { target: ts.ScriptTarget.ES2022 },
}).outputText;

async function run(overrides = {}, fail = false) {
  const requests = [],
    states = [];
  const context = {
    platform: 'web',
    deviceType: undefined,
    analysisPeriod: '2026-11-28',
    baselinePeriod: '2026-11-21',
    observedThrough: '2026-11-30',
    mode: 'NONE',
    scope: 'ALL',
    grouping: 'payType',
    refreshToken: 0,
    historyRetry: 0,
    showCosts: false,
    detailOpen: false,
    shareOpen: true,
    setCostHistory: (value) => states.push({ data: value }),
    setHistoryError: (error) => states.push({ error }),
    getPaymentTrend: async (params) => {
      requests.push(params);
      if (fail) throw new Error('offline');
      return { points: [], series: [] };
    },
    ...overrides,
  };
  const cleanup = new Function(...Object.keys(context), `return (${code.replace(/;\s*$/, '')})();`)(
    ...Object.values(context),
  );
  await new Promise((resolve) => setImmediate(resolve));
  return { requests, states, cleanup };
}

test('opening share alone fetches daily history without opening a detail drawer first', async () => {
  assert.ok(effect.expression.arguments[1].elements.some((node) => node.getText(ast) === 'shareOpen'));
  const { requests, states } = await run();
  assert.equal(requests.length, 1);
  assert.equal(requests[0].attributionType, 'NONE');
  assert.equal(requests[0].granularity, 'day');
  assert.equal(requests[0].endDate, '2026-11-30');
  assert.deepEqual(states.at(-1), { data: { points: [], series: [] } });
});

test('closed share, closed drawer and no costs do not fetch unused history', async () => {
  assert.equal((await run({ shareOpen: false })).requests.length, 0);
});

test('failed history exits loading with an error, and retry changes the cache key even after refresh', async () => {
  const failed = await run({}, true);
  assert.deepEqual(failed.states.at(-1), { error: true });
  const first = await run({ refreshToken: 3 });
  const retried = await run({ refreshToken: 3, historyRetry: 1 });
  assert.notEqual(first.requests[0].cacheBust, retried.requests[0].cacheBust);
});

test('year view inherits empty history and base errors when no latest date exists', () => {
  const text = readFileSync(new URL('./PaymentShareDialog.tsx', import.meta.url), 'utf8');
  const sourceExpr = text.match(/const source = (.*);/)[1],
    failedExpr = text.match(/const failed = (.*);/)[1];
  const resolve = new Function(
    'range',
    'endDate',
    'yearHistory',
    'history',
    'yearError',
    'error',
    `return [${sourceExpr}, ${failedExpr}];`,
  );
  const empty = { points: [], series: [] };
  assert.deepEqual(resolve('year', undefined, null, empty, false, false), [empty, false]);
  assert.deepEqual(resolve('year', undefined, null, null, false, true), [null, true]);
});
