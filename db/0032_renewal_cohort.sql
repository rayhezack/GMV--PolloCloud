-- Preserve the old renewal facts for rollback and pre-2026-05-26 history.
CREATE TABLE IF NOT EXISTS pollo_da_renewal_cohort_daily (
  period TEXT NOT NULL, week_start TEXT NOT NULL, week_end TEXT NOT NULL,
  platform_type TEXT NOT NULL CHECK(platform_type IN ('ALL','WEB','APP','IOS','ANDROID','UNKNOWN')),
  plan_tier TEXT NOT NULL, plan_cycle TEXT NOT NULL,
  expire_sub_cnt INTEGER NOT NULL, expire_user_cnt INTEGER NOT NULL, expire_amount_usd REAL NOT NULL,
  renew_7d_sub_cnt INTEGER NOT NULL, renew_7d_user_cnt INTEGER NOT NULL, renew_7d_amount_usd REAL NOT NULL,
  renew_7d_auto_sub_cnt INTEGER NOT NULL, renew_7d_auto_user_cnt INTEGER NOT NULL, renew_7d_auto_amount_usd REAL NOT NULL,
  renew_7d_amount_rate REAL, renew_7d_auto_amount_rate REAL, renew_7d_auto_user_rate REAL,
  is_7d_closed INTEGER NOT NULL CHECK(is_7d_closed IN (0,1)), source_etl_time TEXT NOT NULL, updated_at INTEGER NOT NULL,
  PRIMARY KEY(period,platform_type,plan_tier,plan_cycle)
);
CREATE INDEX IF NOT EXISTS pollo_da_renewal_cohort_week ON pollo_da_renewal_cohort_daily(week_start,platform_type,plan_tier,plan_cycle);
-- Current interfaces use the auto-only 7d numerator. Keep ALL and tier rows;
-- consumers choose one grain. Cycle details remain available in the base table.
CREATE VIEW IF NOT EXISTS pollo_da_renewal_daily_read AS
SELECT *, 'daily' AS dataset_kind,
  CASE platform_type WHEN 'ALL' THEN 'all' WHEN 'WEB' THEN 'web' ELSE 'app' END AS platform,
  CASE platform_type WHEN 'IOS' THEN 'ios' WHEN 'ANDROID' THEN 'android' WHEN 'WEB' THEN 'web' ELSE NULL END AS device_type,
  renew_7d_auto_user_cnt AS renew_user_cnt, renew_7d_auto_amount_usd AS renew_amount_usd
FROM pollo_da_renewal_cohort_daily WHERE plan_cycle='ALL' AND platform_type<>'UNKNOWN';
CREATE TABLE IF NOT EXISTS pollo_da_renewal_cohort_import (
  id INTEGER PRIMARY KEY CHECK(id=1), warehouse_source TEXT NOT NULL,
  start_date TEXT NOT NULL,end_date TEXT NOT NULL,row_count INTEGER NOT NULL,
  source_sha256 TEXT NOT NULL,imported_at INTEGER NOT NULL
);
