create or replace function public.food_home() returns jsonb language sql stable security definer set search_path='' as $$
 with me as (select team5_private.owner_id() u, date_trunc('week',now() at time zone 'Asia/Seoul')::date monday),
 stock as (
 select l.id,l.revision,l.purchased_at,l.opened_at,l.expiry_date,l.expiry_type,l.ingredient_name as name,l.unit,l.storage_location as location,sum(m.quantity_delta) quantity
 from me join public.inventory_lots l on l.user_id=me.u
 join public.inventory_movements m on m.user_id=l.user_id and m.lot_id=l.id
 group by l.id having sum(m.quantity_delta)>0 order by l.created_at desc limit 300),
 ledger as (select t.id,t.merchant,t.total_krw as total,t.transaction_date as day,
 (select string_agg(i.normalized_name,', ' order by i.normalized_name) from public.transaction_items i
 where i.user_id=t.user_id and i.transaction_id=t.id) as items
 from me join public.transactions t on t.user_id=me.u where t.kind='expense'
 order by t.transaction_date desc,t.created_at desc limit 30)
 select jsonb_build_object(
 'stock',coalesce((select jsonb_agg(stock) from stock),'[]'),
 'ledger',coalesce((select jsonb_agg(ledger) from ledger),'[]'),
 'spent',coalesce((select sum(i.amount_krw) from public.transaction_items i
 join public.transactions t on t.id=i.transaction_id and t.user_id=i.user_id
 where t.user_id=me.u and t.kind='expense' and i.category='food'
 and t.transaction_date between me.monday and me.monday+6),0),
 'preferences',coalesce((select value from public.memories where user_id=me.u and memory_key='meal_v1' and category='meal' limit 1),'{}'),
 'pending',(select j.request_key from public.jobs j where j.user_id=me.u and j.kind='receipt'
 and j.status in ('completed','running') and j.created_at>now()-interval '7 days'
 and not exists(select from public.transactions t where t.user_id=me.u and t.idempotency_key=j.request_key)
 and not exists(select from public.drafts d where d.user_id=me.u and d.job_id=j.id and d.status in ('cancelled','confirmed'))
 order by j.created_at desc limit 1)) from me
$$;
