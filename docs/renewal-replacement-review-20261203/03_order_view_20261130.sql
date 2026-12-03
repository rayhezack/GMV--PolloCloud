WITH base AS (
 SELECT 'order_view' source,UPPER(pay_platform) platform_type,payment_id,user_id,amount_received_usd,sub_order_type_detail
 FROM mc_prd.dwd_pollo_transaction_order_detail_view
 WHERE p_date='20261130' AND is_valid_order=1 AND is_paid_amount=1 AND pay_type='RENEW'
 UNION ALL
 SELECT 'order_fact',UPPER(pay_platform),payment_id,user_id,amount_received_usd,sub_order_type_detail
 FROM mc_prd.dwd_pollo_transaction_order_dip
 WHERE p_date='20261130' AND is_valid_order=1 AND is_paid_amount=1 AND pay_type='RENEW'
), scoped AS (
 SELECT * FROM base
 UNION ALL SELECT source,'APP',payment_id,user_id,amount_received_usd,sub_order_type_detail FROM base WHERE platform_type IN ('IOS','ANDROID')
 UNION ALL SELECT source,'ALL',payment_id,user_id,amount_received_usd,sub_order_type_detail FROM base
)
SELECT source,platform_type,COUNT(*) order_cnt,COUNT(DISTINCT payment_id) distinct_order_cnt,COUNT(DISTINCT user_id) renew_user_cnt,SUM(amount_received_usd) renew_amount_usd,SUM(IF(sub_order_type_detail='RENEWAL_AUTO',amount_received_usd,0)) renewal_auto_amount_usd FROM scoped GROUP BY source,platform_type ORDER BY source,platform_type
