/** Read-only production replay + independent Python oracle + actual Worker SQL route. */
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { build } from 'esbuild';
import { assessDailyGmv, detectGmvAnomalies } from '../worker/anomaly-detector.ts';
const [input, output] = process.argv.slice(2);
if (!input || !output) throw Error('Usage: node --experimental-strip-types scripts/validate-gmv-anomalies.mjs D1-export.json output-directory');
mkdirSync(output, { recursive: true });
const bytes = readFileSync(input), rows = JSON.parse(bytes)[0].results;
const reference = JSON.parse(execFileSync('python3', [fileURLToPath(new URL('./gmv-anomaly-reference.py', import.meta.url)), input], { encoding:'utf8', maxBuffer:10*1024*1024 }));
const near = (a,b) => Math.abs(a-b) <= 1e-9 * Math.max(1,Math.abs(a),Math.abs(b));
const results = [], differences = [];
for(const expected of reference.results){
 const sums=new Map();
 for(const row of rows.filter(r=>r.platform===expected.platform)) sums.set(row.period,(sums.get(row.period)||0)+row.gmv_usd);
 const points=[...sums].map(([period,value])=>({period,value}));
 const actual=assessDailyGmv(points,expected.period,expected.platform);
 const a=actual.assessment;
 const windows=actual.alerts.map(s=>({window:s.window,direction:s.direction}));
 const errors=[];
 if(a.status!==expected.status||a.reason!==expected.reason||JSON.stringify(windows)!==JSON.stringify(expected.windows))errors.push('decision');
 for(const key of ['day','week']){
  const c=a[key], e=expected.comparisons?.[key];
  if(c&&e&&(!near(c.change,e.change)||!near(c.thresholds.lower,e.thresholds.lower)||!near(c.thresholds.upper,e.thresholds.upper)||c.historyCount!==e.historyCount))errors.push(key+' arithmetic');
 }
 if(a.reference&&expected.reference)for(const key of ['median','lower','upper'])if(!near(a.reference[key],expected.reference[key]))errors.push('reference '+key);
 if(actual.alerts.some(s=>s.direction==='down'&&a.week.change>=0||s.direction==='up'&&a.week.change<=0))errors.push('opposite weekly direction');
 if(errors.length)differences.push({period:expected.period,platform:expected.platform,errors,actual,expected});
 results.push({...a,windows,rawCandidate:!!(a.day?.triggeredDirection||a.week?.triggeredDirection)});
}
// Exercise the real Worker entry and SQL with the exact export, not just the pure function.
const db=new DatabaseSync(':memory:');
db.exec(`CREATE TABLE pollo_da_fact_rows(dataset,period,week_start,platform,gmv_usd,dataset_kind,attribution_type,pay_category,pay_type);
 CREATE VIEW pollo_da_fact_rows_read AS SELECT * FROM pollo_da_fact_rows;
 CREATE TABLE pollo_da_chain_funnel(period);
 CREATE TABLE pollo_da_renewal_daily_read(period,platform_type,plan_tier);`);
const insert=db.prepare("INSERT INTO pollo_da_fact_rows VALUES('pay_type',?,?,?,?,'daily','NONE',?,'实测分项')");
for(const r of rows)insert.run(r.period,r.week_start,r.platform,r.gmv_usd,r.pay_category);
db.prepare('INSERT INTO pollo_da_chain_funnel VALUES(?)').run(reference.latestDay);
db.prepare("INSERT INTO pollo_da_renewal_daily_read VALUES(?,'ALL','ALL')").run(reference.latestDay);
const DB={prepare(sql){const statement=db.prepare(sql);const bound=(binds=[])=>({bind:(...v)=>bound(v),first:async()=>statement.get(...binds),all:async()=>({results:statement.all(...binds)})});return bound();}};
const bundle=await build({entryPoints:['worker/index.ts'],bundle:true,platform:'node',format:'esm',write:false,logLevel:'silent'});
const {gmvAnomalies}=await import(`data:text/javascript;base64,${Buffer.from(bundle.outputFiles[0].text).toString('base64')}`);
const cases=[];
for(const day of ['2026-12-01','2026-12-02','2026-12-03']){
 const actual=await(await gmvAnomalies({DB},day,'web')).json();
 const pure=detectGmvAnomalies(rows.filter(r=>r.period>=new Date(Date.parse(day)-210*86400000).toISOString().slice(0,10)&&r.period<=day),day,'web');
 if(JSON.stringify(actual)!==JSON.stringify(pure))differences.push({period:day,errors:['Worker SQL vs pure detector']});
 cases.push(actual);
}
db.close();
const report={passed:!differences.length&&!reference.sourceDifferences.length,inputSha256:createHash('sha256').update(bytes).digest('hex'),comparisons:results.length,sourceDifferences:reference.sourceDifferences,differences,cases,results};
writeFileSync(join(output,'cross-validation.json'),JSON.stringify(report,null,2));
writeFileSync(join(output,'python-reference.json'),JSON.stringify(reference,null,2));
writeFileSync(join(output,'daily-decisions.csv'),['period,platform,status,reason,DoD,WoW,referenceMedian,referenceLower,referenceUpper,confirmedWindows',...results.map(r=>[r.period,r.platform,r.status,r.reason,r.day?.change,r.week?.change,r.reference?.median,r.reference?.lower,r.reference?.upper,r.windows.map(w=>w.window+':'+w.direction).join('|')].join(','))].join('\n'));
const caseRows=results.filter(r=>r.period>='2026-12-01').map(r=>`| ${r.period} | ${r.platform} | ${r.day?(r.day.change*100).toFixed(2)+'%':'—'} | ${r.week?(r.week.change*100).toFixed(2)+'%':'—'} | ${r.status} / ${r.reason} | ${r.windows.map(w=>w.window+':'+w.direction).join(',')||'无'} |`);
writeFileSync(join(output,'REPORT.md'),`# 日级GMV异动独立交叉核验\n\n通过：${report.passed}；${results.length}个端×日期判断，差异${differences.length}，总GMV与Web+App金额差异${reference.sourceDifferences.length}。\n\n输入SHA256：${report.inputSha256}\n\nTypeScript生产检测器对比独立Python实现；另用真实Worker SQL路由核验12/1、12/2、12/3，检查未来数据隔离、两比较方向、阈值、历史正常区间。未调用模型、未修改D1。\n\n| 日期 | 端 | 环比 | 上周同日 | 判断 | 已确认方向 |\n|---|---|---:|---:|---|---|\n${caseRows.join('\n')}\n\n90天范围内，单项超阈值候选${results.filter(r=>r.rawCandidate).length}个，交叉确认异常${results.filter(r=>r.status==='anomaly').length}个。未确认候选不等于已被人工标注的误报；这是口径与算术一致性核验，不是基于标注样本的准确率评估。明细见daily-decisions.csv。\n`);
console.log(JSON.stringify({passed:report.passed,comparisons:results.length,differences:differences.length,sourceDifferences:reference.sourceDifferences.length,report:join(output,'REPORT.md')}));
if(!report.passed)process.exitCode=1;
