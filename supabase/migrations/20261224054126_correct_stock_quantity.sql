-- Revision guards edits to dates and units. Consumption is checked against the live balance.
alter table public.inventory_lots add column revision uuid not null default gen_random_uuid();
create schema team5_stock;
revoke all on schema team5_stock from public,anon;
grant usage on schema team5_stock to authenticated;

create function team5_stock.correct(p jsonb) returns numeric
language plpgsql security definer set search_path='' as $$
declare
  u uuid:=team5_private.owner_id();
  row_lot public.inventory_lots;
  k uuid:=(p->>'request_id')::uuid;
  target numeric:=(p->>'quantity')::numeric;
  balance numeric;
  new_unit text:=btrim(p->>'unit');
  purchased date:=(p->>'purchased_at')::date;
  opened date:=(p->>'opened_at')::date;
  label_date date:=(p->>'expiry_date')::date;
begin
  perform pg_advisory_xact_lock(hashtext(u::text));
  select * into row_lot from public.inventory_lots
    where user_id=u and id=(p->>'lot')::uuid for update;
  if not found then raise exception 'missing_lot'; end if;
  select sum(quantity_delta) into balance from public.inventory_movements
    where user_id=u and lot_id=row_lot.id;
  if k is null or target is null or target not between 0.001 and 999999
     or target<>round(target,3) or coalesce(length(new_unit),0) not between 1 and 80
     or (row_lot.unit<>'보유분' and new_unit<>row_lot.unit)
     or (new_unit='보유분' and target<>balance)
     or purchased>(now() at time zone 'Asia/Seoul')::date
     or opened>(now() at time zone 'Asia/Seoul')::date or opened<purchased
     then raise exception 'invalid_amount'; end if;
  if row_lot.revision=k then
    if row_lot.unit<>new_unit or row_lot.purchased_at is distinct from purchased
       or row_lot.opened_at is distinct from opened or row_lot.expiry_date is distinct from label_date
       or balance is distinct from target then raise exception 'different_body'; end if;
    return balance;
  end if;
  if row_lot.revision is distinct from (p->>'revision')::uuid
     or balance is null or balance<=0 or balance is distinct from (p->>'expected')::numeric
     or exists(select 1 from public.inventory_movements where user_id=u and idempotency_key=k)
     then raise exception 'different_body'; end if;
  if balance<>target then
    insert into public.inventory_movements(user_id,lot_id,kind,quantity_delta,idempotency_key,reason)
    values(u,row_lot.id,'adjust',target-balance,k,'남은 수량 수정');
  end if;
  update public.inventory_lots set unit=new_unit,purchased_at=purchased,opened_at=opened,
    expiry_date=label_date,expiry_type=case when label_date is not null then 'label' end,revision=k
    where user_id=u and id=row_lot.id;
  return target;
end $$;
revoke all on function team5_stock.correct(jsonb) from public,anon;
grant execute on function team5_stock.correct(jsonb) to authenticated;

create function public.correct_stock(p jsonb) returns numeric
language sql security invoker set search_path='' as $$ select team5_stock.correct(p) $$;
revoke all on function public.correct_stock(jsonb) from public,anon;
grant execute on function public.correct_stock(jsonb) to authenticated;

create or replace function public.food_home() returns jsonb language sql stable security definer set search_path='' as $$
 with me as (select team5_private.owner_id() u, date_trunc('week',now() at time zone 'Asia/Seoul')::date monday),
 stock as (
 select l.id,l.revision,l.purchased_at,l.opened_at,l.expiry_date,l.ingredient_name as name,l.unit,l.storage_location as location,sum(m.quantity_delta) quantity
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
 and not exists(select from public.drafts d where d.user_id=me.u and d.job_id=j.id and d.status='cancelled')
 order by j.created_at desc limit 1)) from me
$$;
