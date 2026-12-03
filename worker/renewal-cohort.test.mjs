import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {DatabaseSync} from 'node:sqlite';
import {RENEWAL_COLUMNS,renewalRefreshRanges,renewalTotalsRows} from '../shared/renewal-source.ts';
import {buildRenewalSql} from '../server/modules/maxcompute/renewal-sql.ts';
import {renewalRowsByDate,publishRenewalRows} from './renewal-store.ts';
import {buildChainComparison} from './chain-comparison.ts';
import {coverageQuery} from './data-coverage.ts';

function payload(overrides={}) {
 const rows=['ALL','WEB','APP','IOS','ANDROID'].map(platform_type=>({period:'2026-11-30',week_start:'2026-11-28',week_end:'2026-12-04',platform_type,plan_tier:'ALL',plan_cycle:'ALL',expire_sub_cnt:10,expire_user_cnt:9,expire_amount_usd:100,renew_7d_sub_cnt:6,renew_7d_user_cnt:5,renew_7d_amount_usd:60,renew_7d_auto_sub_cnt:5,renew_7d_auto_user_cnt:4,renew_7d_auto_amount_usd:50,renew_7d_amount_rate:0.6,renew_7d_auto_amount_rate:0.5,renew_7d_auto_user_rate:4/9,is_7d_closed:0,source_etl_time:'2026-12-03 03:36:58',source_row_count:5,...overrides}));
 const column_names=[...RENEWAL_COLUMNS,'source_row_count'];
 return {column_names,rows:rows.map(r=>column_names.map(c=>r[c]))};
}
test('source retains both amount rates and distinct rollups, accepts open 7d data, rejects unsafe dates',()=>{
 const sql=buildRenewalSql('2026-11-30','2026-12-02');
 assert.match(sql,/mc_prd.ads_pollo_transaction_renewal_cohort_daily_dip/);
 for(const rate of ['renew_7d_amount_rate','renew_7d_auto_amount_rate','renew_7d_auto_user_rate'])assert.match(sql,new RegExp(rate));
 assert.doesNotMatch(sql,/is_7d_closed\s*=\s*1/);
 assert.throws(()=>buildRenewalSql('2026-05-25','2026-05-26'));
 assert.throws(()=>buildRenewalSql('2026-02-30','2026-11-30'));
 const ranges=renewalRefreshRanges('2026-12-03');
 assert.equal(ranges.length,6);assert.equal(ranges[0].end,'2026-12-02');assert.equal(ranges.at(-1).start,'2026-10-24');
 assert.equal(ranges.reduce((n,r)=>n+(Date.parse(r.end)-Date.parse(r.start))/86400000+1,0),40);
 assert.equal(renewalRefreshRanges('2026-05-27').at(-1).start,'2026-05-26');
 const coverage=coverageQuery('renewal','all');assert.equal(coverage.table,'pollo_da_renewal_daily_read');assert.deepEqual(coverage.binds,['ALL']);
});
test('validated daily transactions preserve existing data on write failure, and keep NULL rates for zero denominators',async()=>{
 const sqlite=new DatabaseSync(':memory:');sqlite.exec(readFileSync('db/0032_renewal_cohort.sql','utf8'));let fail=false;
 const db={prepare(sql){return {sql,values:[],bind(...v){this.values=v;return this;}}},async batch(statements){sqlite.exec('BEGIN');try{for(const [i,s] of statements.entries()){if(fail&&i===1)throw Error('injected');sqlite.prepare(s.sql).run(...s.values)}sqlite.exec('COMMIT')}catch(e){sqlite.exec('ROLLBACK');throw e;}}};
 try{
  const rows=renewalRowsByDate(payload(),'2026-11-30','2026-11-30');
  await publishRenewalRows(db,rows);await publishRenewalRows(db,rows);
  assert.equal(sqlite.prepare('SELECT COUNT(*) n FROM pollo_da_renewal_cohort_daily').get().n,5);
  assert.equal(sqlite.prepare("SELECT renew_amount_usd n FROM pollo_da_renewal_daily_read WHERE platform_type='ALL'").get().n,50);
  fail=true;await assert.rejects(publishRenewalRows(db,rows),/injected/);assert.equal(sqlite.prepare('SELECT COUNT(*) n FROM pollo_da_renewal_cohort_daily').get().n,5);
  fail=false;await publishRenewalRows(db,renewalRowsByDate(payload({expire_amount_usd:0,renew_7d_amount_rate:null,renew_7d_auto_amount_rate:null}),'2026-11-30','2026-11-30'));
  assert.equal(sqlite.prepare("SELECT renew_7d_auto_amount_rate n FROM pollo_da_renewal_cohort_daily WHERE platform_type='ALL'").get().n,null);
 }finally{sqlite.close()}
});
test('incomplete rollups, wrong rates, duplicate keys and truncated pages cannot publish',()=>{
 for(const p of [payload({source_row_count:6}),payload({renew_7d_auto_amount_rate:0.99}),payload({expire_user_cnt:3}),payload({week_start:'2026-11-29'})])assert.throws(()=>renewalRowsByDate(p,'2026-11-30','2026-11-30'));
 const p=payload();p.rows.pop();assert.throws(()=>renewalRowsByDate(p,'2026-11-30','2026-11-30'));
});
test('overall three factors use ALL distinct people, tier breakdowns stay independent',()=>{
 const source=[];const pay=[];
 for(const [period,amount] of [['2026-11-29',100],['2026-11-30',120]]){
  for(const [plan_tier,expire,paid,gmv] of [['ALL',100,50,amount],['PRO',70,35,amount*0.7],['LITE',40,20,amount*0.3]])source.push({period,platform:'all',plan_tier,expire_user_cnt:expire,renew_user_cnt:paid,renew_amount_usd:gmv});
  pay.push({period,gmv_usd:amount+10});
 }
 assert.equal(renewalTotalsRows(source).length,2);
 const p={platform:'all',mode:'day',baseline:'2026-11-29',analysis:'2026-11-30',chainType:'renewal',populationDimension:'creation'};
 const result=buildChainComparison(p,source,pay);
 assert.equal(result.ready,true);assert.equal(result.factors.find(f=>f.key==='expireUserCnt').current,100);
 assert.equal(result.factors.find(f=>f.key==='renewalRate').current,0.5);
 assert.equal(result.groups.length,2);assert.equal(result.groups.some(g=>g.key==='ALL'),false);
 assert.ok(Math.abs(result.residual.current-10)<1e-10);
 const tier=buildChainComparison({...p,planTier:'PRO'},source,pay);assert.equal(tier.factors.find(f=>f.key==='expireUserCnt').current,70);
});
