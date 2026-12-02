import { ADS_D1_TABLE } from '../shared/ads-source.ts';
import type { MaxComputeQueryResult } from '../server/modules/maxcompute/result-types';

export const ADS_COLUMNS = [
  'period',
  'week_start',
  'week_end',
  'channel',
  'country',
  'platform',
  'cost_usd',
  'impressions',
  'clicks',
  'register_user_cnt',
  'gmv_d0',
  'gmv_d14',
  'gmv_d30',
  'gmv_d60',
  'gmv_d90',
  'gmv_d180',
] as const;
type AdsRow = Array<string | number | null>;
type Statement = { bind(...values: unknown[]): Statement };
type Database = { prepare(sql: string): Statement; batch(statements: Statement[]): Promise<unknown> };

/** Validate the complete range before replacing any published date. */
export function adsRowsByDate(payload: MaxComputeQueryResult, start: string, end: string) {
  const columns = payload.column_names.map((column) => column.toLowerCase());
  if ([...ADS_COLUMNS, 'source_row_count'].some((column) => !columns.includes(column)))
    throw new Error('广告查询结果缺少必要列');
  if (!payload.rows.length) throw new Error(`广告 ${start}~${end} 返回空结果，已保留原数据`);
  const keys = new Set<string>(),
    days = new Map<string, AdsRow[]>();
  for (const values of payload.rows) {
    const row = Object.fromEntries(columns.map((column, index) => [column, values[index]]));
    if (Number(row.source_row_count) !== payload.rows.length) throw new Error('广告分页结果不完整，已阻止发布');
    const record = ADS_COLUMNS.map((column, index): string | number | null => {
      const value = row[column];
      if (index < 3) return String(value ?? '').slice(0, 10);
      if (index < 6) return String(value ?? '').trim();
      const number = value == null || value === '' ? null : Number(value);
      if (number == null ? index <= 10 : !Number.isFinite(number) || number < 0)
        throw new Error('广告结果含无效数值，已阻止写入');
      return number;
    });
    const period = String(record[0]),
      key = record.slice(0, 1).concat(record.slice(3, 6)).join('|');
    const time = Date.parse(`${period}T00:00:00Z`);
    if (!Number.isFinite(time)) throw new Error('广告日期无效，已阻止写入');
    const week = new Date(time - ((new Date(time).getUTCDay() + 1) % 7) * 86400000).toISOString().slice(0, 10);
    if (
      period < start ||
      period > end ||
      !Number.isFinite(time) ||
      record[1] !== week ||
      record[2] !== new Date(Date.parse(week) + 6 * 86400000).toISOString().slice(0, 10) ||
      keys.has(key) ||
      !record[3] ||
      !record[4] ||
      !['WEB', 'APP'].includes(String(record[5]))
    )
      throw new Error('广告结果日期或维度异常，已阻止写入');
    keys.add(key);
    const records = days.get(period) ?? [];
    records.push(record);
    days.set(period, records);
  }
  for (let day = start; day <= end; day = new Date(Date.parse(day) + 86400000).toISOString().slice(0, 10)) {
    if (!days.has(day)) throw new Error(`广告 ${day} 缺失，已保留原数据`);
  }
  return days;
}

export async function publishAdsRows(db: Database, rows: Map<string, AdsRow[]>, now = Date.now()) {
  let count = 0;
  const insert = `INSERT INTO ${ADS_D1_TABLE} (${ADS_COLUMNS.join(',')},updated_at) VALUES (${Array(17).fill('?').join(',')})`;
  for (const [day, records] of rows) {
    await db.batch([
      db.prepare(`DELETE FROM ${ADS_D1_TABLE} WHERE period=?`).bind(day),
      ...records.map((record) => db.prepare(insert).bind(...record, now)),
    ]);
    count += records.length;
  }
  return count;
}
