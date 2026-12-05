import test from 'node:test';
import assert from 'node:assert/strict';
import {
  completedDailyDiagnosisScopes,
  dailyDiagnosisScopes,
  pendingDailyDiagnosisTasks,
} from './daily-diagnosis-scope.ts';

test('pendingDailyDiagnosisTasks omits empty or completed scopes', () => {
  const result = pendingDailyDiagnosisTasks(
    ['all', 'web', 'app'],
    {
      all: { platform: 'all', period: '2026-12-01', baseline: '2026-11-24', status: 'success', updatedAt: '' },
      web: { platform: 'web', period: '2026-12-01', baseline: '2026-11-24', status: 'success', updatedAt: '' },
    },
    {},
  );
  assert.deepEqual(result, { items: [], sharedNote: '' });
});

test('pendingDailyDiagnosisTasks collapses identical notice across multiple scopes into sharedNote', () => {
  const notice = '监测规则或信号已更新，历史报告不作为当前诊断；等待重新核验';
  const result = pendingDailyDiagnosisTasks(
    ['all', 'web', 'app'],
    {
      all: { platform: 'all', period: '2026-12-01', baseline: '2026-11-24', status: 'waiting', updatedAt: '', error: notice },
      web: { platform: 'web', period: '2026-12-01', baseline: '2026-11-24', status: 'waiting', updatedAt: '', error: notice },
      app: { platform: 'app', period: '2026-12-01', baseline: '2026-11-24', status: 'waiting', updatedAt: '', error: notice },
    },
    {},
  );
  assert.equal(result.items.length, 3);
  assert.equal(result.sharedNote, notice);
});

test('pendingDailyDiagnosisTasks preserves distinct per-scope messages', () => {
  const result = pendingDailyDiagnosisTasks(
    ['all', 'web'],
    {
      all: { platform: 'all', period: '2026-12-01', baseline: '2026-11-24', status: 'waiting', updatedAt: '', error: '等待核验' },
      web: { platform: 'web', period: '2026-12-01', baseline: '2026-11-24', status: 'failed', updatedAt: '', error: '模型超时' },
    },
    {},
  );
  assert.equal(result.sharedNote, '');
  assert.deepEqual(
    result.items.map((item) => [item.scope, item.message]),
    [
      ['all', '等待核验'],
      ['web', '模型超时'],
    ],
  );
});

test('dailyDiagnosisScopes and completedDailyDiagnosisScopes match period and status', () => {
  const scopes = dailyDiagnosisScopes(
    [{ platform: 'web', metric: 'totalGmv', period: '2026-12-01', baselinePeriod: '2026-11-24', window: 'week', direction: 'up', change: 0.474 }],
    '2026-12-01',
  );
  assert.deepEqual(scopes, ['all', 'web']);
  const done = completedDailyDiagnosisScopes(
    scopes,
    {
      all: {
        platform: 'all',
        period: '2026-12-01',
        baseline: '2026-11-24',
        status: 'success',
        updatedAt: '',
        report: { periodEnd: '2026-12-01' },
      },
      web: { platform: 'web', period: '2026-12-01', baseline: '2026-11-24', status: 'waiting', updatedAt: '' },
    },
    '2026-12-01',
  );
  assert.deepEqual(done, ['all']);
});
