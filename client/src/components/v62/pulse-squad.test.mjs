import assert from 'node:assert/strict';
import test from 'node:test';
import {
  PULSE_SQUAD,
  PULSE_SQUAD_ORDER,
  buildPulseAnswer,
  buildPulseBriefing,
  buildPulseWhispers,
  resolvePulseMood,
  resolvePulseSpecialist,
} from './pulse-squad.ts';

const baseCurrent = {
  period: '2026-12-03',
  totalGmv: 166280,
  activeGmv: 116764,
  renewalGmv: 43992,
  renewalRate: 0.6475,
  activeOrders: 4517,
  totalOrders: 6120,
  activePayTypeGmv: {
    upgrade: 42000,
    subscription: 34000,
    credit_pack: 40764,
  },
  totalPayTypeGmv: {
    upgrade: 42000,
    subscription: 34000,
    credit_pack: 40764,
    renewal: 43992,
    api: 5524,
  },
};

const basePrevious = {
  period: '2026-11-26',
  totalGmv: 148772,
  activeGmv: 99115,
  renewalGmv: 43797,
  renewalRate: 0.6214,
  activeOrders: 3900,
  totalOrders: 5500,
  activePayTypeGmv: {
    upgrade: 31000,
    subscription: 28000,
    credit_pack: 40115,
  },
  totalPayTypeGmv: {
    upgrade: 31000,
    subscription: 28000,
    credit_pack: 40115,
    renewal: 43797,
    api: 5860,
  },
};

const FORBIDDEN_TERMS = /LMDI|Shapley|显著|大幅|明显|极大|非常|因子效应|日均金额效应|平稳向好|转化向好|表现走强/;

test('auto-handoff selects specialist by metric, attribution mode, and confirmed anomaly', () => {
  assert.equal(resolvePulseSpecialist({ metric: 'totalGmv', attrMode: 'payment', hasAnomaly: false }), 'cloud');
  assert.equal(resolvePulseSpecialist({ metric: 'activeGmv', attrMode: 'payment', hasAnomaly: false }), 'bean');
  assert.equal(resolvePulseSpecialist({ metric: 'totalGmv', attrMode: 'chain', hasAnomaly: false }), 'bean');
  assert.equal(resolvePulseSpecialist({ metric: 'renewalRate', attrMode: 'payment', hasAnomaly: false }), 'clover');
  assert.equal(resolvePulseSpecialist({ metric: 'totalGmv', attrMode: 'renewal', hasAnomaly: false }), 'clover');
  assert.equal(resolvePulseSpecialist({ metric: 'totalGmv', attrMode: 'payment', hasAnomaly: true }), 'drop');
});

test('mood strictly follows real data direction and anomaly alerts', () => {
  const dropAlert = {
    platform: 'all',
    metric: 'totalGmv',
    period: '2026-12-01',
    baselinePeriod: '2026-11-24',
    window: 'week',
    direction: 'down',
    change: -0.15,
  };
  const peakAlert = { ...dropAlert, period: '2026-11-28', direction: 'up', change: 0.222 };

  assert.equal(
    resolvePulseMood({ specialist: 'drop', current: baseCurrent, previous: basePrevious, primaryAlert: dropAlert }),
    'care',
  );
  assert.equal(
    resolvePulseMood({ specialist: 'drop', current: baseCurrent, previous: basePrevious, primaryAlert: peakAlert }),
    'excited',
  );
  assert.equal(resolvePulseMood({ specialist: 'cloud', current: baseCurrent, previous: basePrevious }), 'happy');
});

test('activeGmv briefing follows Ray GMV diagnosis voice with signed contributions and clickable guides', () => {
  const brief = buildPulseBriefing({
    selectedDay: '2026-12-03',
    platform: 'web',
    metric: 'activeGmv',
    attrMode: 'chain',
    current: baseCurrent,
    previous: basePrevious,
    alerts: [],
  });
  assert.equal(brief.specialist, 'bean');
  assert.doesNotMatch(`${brief.headline} ${brief.badgeText} ${brief.summary}`, FORBIDDEN_TERMS);
  assert.match(brief.headline, /\+17\.8%/);
  assert.match(brief.summary, /套餐升级（\+\$11,000，占净增 62\.3%）/);
  assert.match(brief.summary, /次要为首订（\+\$6,000，占 34\.0%）/);
  assert.ok(brief.guides.length >= 2);
  assert.equal(brief.guides[0].kind, 'chain');
  assert.equal(brief.guides[1].kind, 'payment');
  assert.equal(brief.guides[1].payType, '套餐升级');
});

test('decline briefing labels drags instead of positive drivers and reports opposite offsets when needed', () => {
  const downCurrent = {
    ...baseCurrent,
    activeGmv: 92000,
    activePayTypeGmv: {
      upgrade: 25000,
      subscription: 24000,
      credit_pack: 43000,
    },
  };
  const brief = buildPulseBriefing({
    selectedDay: '2026-12-03',
    platform: 'web',
    metric: 'activeGmv',
    attrMode: 'chain',
    current: downCurrent,
    previous: basePrevious,
    alerts: [],
  });
  assert.doesNotMatch(`${brief.headline} ${brief.badgeText} ${brief.summary}`, FORBIDDEN_TERMS);
  assert.match(brief.summary, /拖累集中在套餐升级（−\$6,000）与首订（−\$4,000）/);
  assert.match(brief.summary, /积分包（\+\$2,885）形成对冲/);
});

test('renewal specialist formats rate difference strictly in pp, keeps sources separate, and handles missing data without zero fill', () => {
  const brief = buildPulseBriefing({
    selectedDay: '2026-12-03',
    platform: 'all',
    metric: 'renewalRate',
    attrMode: 'renewal',
    current: baseCurrent,
    previous: basePrevious,
    alerts: [],
  });
  assert.equal(brief.specialist, 'clover');
  assert.doesNotMatch(`${brief.headline} ${brief.badgeText} ${brief.summary}`, FORBIDDEN_TERMS);
  assert.match(brief.summary, /64\.75%/);
  assert.match(brief.summary, /\+2\.61\s*pp/);
  assert.equal(brief.guides[0].kind, 'chain');
  assert.equal(brief.guides[0].chainType, 'renewal');

  const missingBrief = buildPulseBriefing({
    selectedDay: '2026-12-03',
    platform: 'all',
    metric: 'renewalRate',
    attrMode: 'renewal',
    current: { ...baseCurrent, renewalRate: null },
    previous: basePrevious,
    alerts: [],
  });
  assert.equal(missingBrief.mood, 'happy');
  assert.match(missingBrief.summary, /—/);
  assert.equal(missingBrief.guides[0].kind, 'data');
});

test('Pulse answers follow diagnosis style, route to specialists, and expose actionable links', () => {
  const renewalAnswer = buildPulseAnswer({
    query: '续订率今天怎么样',
    selectedDay: '2026-12-03',
    platform: 'all',
    current: baseCurrent,
    previous: basePrevious,
    alerts: [],
  });
  assert.equal(renewalAnswer.specialist, 'clover');
  assert.doesNotMatch(`${renewalAnswer.title} ${renewalAnswer.body}`, FORBIDDEN_TERMS);
  assert.match(renewalAnswer.body, /64\.75%/);
  assert.match(renewalAnswer.body, /\+2\.61\s*pp/);
  assert.equal(renewalAnswer.action?.kind, 'chain');

  const anomAnswer = buildPulseAnswer({
    query: '为什么有异动',
    selectedDay: '2026-12-03',
    platform: 'all',
    current: baseCurrent,
    previous: basePrevious,
    alerts: [],
    latestAnomalyDate: '2026-12-01',
  });
  assert.equal(anomAnswer.specialist, 'drop');
  assert.doesNotMatch(`${anomAnswer.title} ${anomAnswer.body}`, FORBIDDEN_TERMS);
  assert.equal(anomAnswer.action?.date, '2026-12-01');
});

test('specialist roles use formal commercial-analytics titles without colloquial nicknames', () => {
  const labels = PULSE_SQUAD_ORDER.map((id) => PULSE_SQUAD[id].label);
  assert.deepEqual(labels, ['大盘分析师', '链路分析师', '续订分析师', '异动分析师']);
  const informal = /云团团|蓝豆豆|幸运草|小火苗|小伙伴|接棒|订单当量/;
  for (const id of PULSE_SQUAD_ORDER) {
    assert.doesNotMatch(`${PULSE_SQUAD[id].label} ${PULSE_SQUAD[id].hint}`, informal);
    const whispers = buildPulseWhispers({
      specialist: id,
      selectedDay: '2026-12-03',
      current: baseCurrent,
      previous: basePrevious,
      hasDownAnomaly: id === 'drop',
    });
    assert.doesNotMatch(whispers.join(' '), informal);
  }
  const activeBrief = buildPulseBriefing({
    selectedDay: '2026-12-03',
    platform: 'web',
    metric: 'activeGmv',
    attrMode: 'chain',
    current: baseCurrent,
    previous: basePrevious,
    alerts: [],
  });
  assert.doesNotMatch(activeBrief.promptHint, informal);
});
