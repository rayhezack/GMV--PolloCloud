import { RENEWAL_COLUMNS, RENEWAL_D1_TABLE } from '../shared/renewal-source.ts';
import type { MaxComputeQueryResult } from '../server/modules/maxcompute/result-types';
type Statement = { bind(...values: unknown[]): Statement };
type Database = { prepare(sql: string): Statement; batch(statements: Statement[]): Promise<unknown> };
type Row = Array<string | number | null>;

export function renewalRowsByDate(payload: MaxComputeQueryResult, start: string, end: string, platform?: string) {
  const columns = payload.column_names.map(name => name.toLowerCase());
  if ([...RENEWAL_COLUMNS,'source_row_count'].some(name => !columns.includes(name))) throw new Error('续订查询缺少必要列');
  if (!payload.rows.length) throw new Error('续订返回空结果，已保留原数据');
  const days = new Map<string, Row[]>(), keys = new Set<string>();
  for (const values of payload.rows) {
    const source = Object.fromEntries(columns.map((name,i) => [name,values[i]]));
    if (Number(source.source_row_count) !== payload.rows.length) throw new Error('续订分页结果不完整');
    const row = RENEWAL_COLUMNS.map((name,index) => {
      const value = source[name];
      if (index < 6 || name === 'source_etl_time') {
        if (value == null || String(value).trim() === '') throw new Error('续订维度或来源时间缺失');
        return String(value);
      }
      if (value == null && index >= 15 && index <= 17) return null;
      const n = value == null || value === '' ? NaN : Number(value);
      if (!Number.isFinite(n) || n < 0) throw new Error('续订数值无效');
      if ((name.endsWith('_cnt') || name === 'is_7d_closed') && !Number.isInteger(n)) throw new Error('续订人数/订阅数非整数');
      return n;
    });
    const period = String(row[0]), time = Date.parse(`${period}T00:00:00Z`);
    if (!Number.isFinite(time)) throw new Error('续订日期无效');
    const week = new Date(time - ((new Date(time).getUTCDay()+1)%7)*86400000).toISOString().slice(0,10);
    const scope = String(row[3]);
    const allowed = platform === 'web' ? ['WEB'] : platform === 'app' ? ['APP','IOS','ANDROID'] : ['ALL','WEB','APP','IOS','ANDROID','UNKNOWN'];
    if (period < start || period > end || new Date(time).toISOString().slice(0,10) !== period || row[1] !== week || row[2] !== new Date(Date.parse(week)+6*86400000).toISOString().slice(0,10) || !allowed.includes(scope) || ![0,1].includes(Number(row[18]))) throw new Error('续订日期/周/端异常');
    const key = row.slice(0,1).concat(row.slice(3,6)).join('|');
    if (keys.has(key)) throw new Error('续订维度键重复');
    keys.add(key);
    for (const [numerator,denominator,rate] of [[11,8,15],[14,8,16],[13,7,17]]) {
      const expected = Number(row[denominator]) > 0 ? Number(row[numerator])/Number(row[denominator]) : null;
      if (expected == null ? row[rate] !== null : row[rate] == null || Math.abs(Number(row[rate])-expected) > 1e-10*Math.max(1,expected)) throw new Error('续订率与分子分母不一致');
    }
    if (Number(row[13]) > Number(row[7]) || Number(row[13]) > Number(row[10]) || Number(row[14]) > Number(row[11])+0.0001) throw new Error('续订自动扣费超出对应分母');
    const records = days.get(period) ?? []; records.push(row); days.set(period,records);
  }
  const required = platform === 'web' ? ['WEB'] : platform === 'app' ? ['APP','IOS','ANDROID'] : ['ALL','WEB','APP','IOS','ANDROID'];
  for (let day=start;day<=end;day=new Date(Date.parse(day)+86400000).toISOString().slice(0,10)) {
    const rows = days.get(day);
    if (!rows || required.some(scope => !rows.some(row => row[3]===scope && row[4]==='ALL' && row[5]==='ALL'))) throw new Error(`续订 ${day} 缺少去重汇总，保留原数据`);
  }
  return days;
}

export async function publishRenewalRows(db: Database, days: Map<string,Row[]>, platform?: string, now=Date.now()) {
  let count=0;
  const scope = platform === 'web' ? " AND platform_type='WEB'" : platform === 'app' ? " AND platform_type IN ('APP','IOS','ANDROID')" : '';
  const insert=`INSERT INTO ${RENEWAL_D1_TABLE} (${RENEWAL_COLUMNS.join(',')},updated_at) VALUES (${Array(RENEWAL_COLUMNS.length+1).fill('?').join(',')})`;
  for (const [day,rows] of days) {
    await db.batch([db.prepare(`DELETE FROM ${RENEWAL_D1_TABLE} WHERE period=?${scope}`).bind(day),...rows.map(row=>db.prepare(insert).bind(...row,now))]);
    count+=rows.length;
  }
  return count;
}
