import test from 'node:test';
import assert from 'node:assert/strict';
import { currentDiagnosisSignals, reconcileDailyDiagnosis, sameDiagnosisPolicy } from './daily-diagnosis-policy.ts';
const period='2026-12-02', method='daily_weekly_weekday_confirmed_v2';
const signal={platform:'web',period,metric:'totalGmv',window:'week',baselinePeriod:'2026-11-25',direction:'up',validation:{method,status:'anomaly'}};
const status={platform:'web',period,baseline:'2026-12-01',status:'success',report:{markdown:'old decline'},task:{runId:'old'}};
const detection={method,latestDay:period,alerts:[signal],monitoredPlatforms:['all','web','app']};
test('a saved old-rule or opposite-direction report cannot stay current after rule migration',()=>{
 for(const stored of [[{...signal,validation:undefined}], [{...signal,direction:'down'}]]){
  const next=reconcileDailyDiagnosis(status,stored,detection);
  assert.equal(next.status,'waiting');assert.equal(next.report,undefined);assert.equal(next.task,undefined);
 }
 assert.equal(sameDiagnosisPolicy([signal],[signal]),true);
});
test('a cleared false positive is displayed as clear with no report or retryable task',()=>{
 const next=reconcileDailyDiagnosis(status,[signal],{...detection,alerts:[]});
 assert.equal(next.status,'clear');assert.equal(next.report,undefined);assert.equal(next.task,undefined);
});
test('missing monitoring data stays waiting rather than being declared normal',()=>{
 assert.equal(reconcileDailyDiagnosis(status,[signal],{...detection,monitoredPlatforms:[],alerts:[]}).status,'waiting');
});
test('valid reports stay available and overall companions follow the confirmed client baseline',()=>{
 assert.equal(reconcileDailyDiagnosis(status,[signal],detection),status);
 assert.deepEqual(currentDiagnosisSignals([signal],'all',period),[signal]);
 assert.deepEqual(currentDiagnosisSignals([signal],'app',period),[]);
});
