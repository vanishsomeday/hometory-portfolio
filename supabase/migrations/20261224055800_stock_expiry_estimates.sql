-- Save the displayed estimate once. Quantity edits must preserve its provenance.
create or replace function public.confirm_food(k uuid,p jsonb) returns uuid language plpgsql security definer set search_path='' as $$
declare u uuid:=team5_private.owner_id(); tx uuid; item uuid; lot uuid; job uuid; draft uuid;
 old_hash text; x jsonb; total bigint:=(p->>'total')::bigint; subtotal bigint:=0; n numeric; amt bigint;
begin
 perform pg_advisory_xact_lock(hashtext(u::text));
 select id,request_hash into tx,old_hash from public.transactions where user_id=u and idempotency_key=k;
 if found then
  if old_hash<>md5(p::text) then raise exception 'different_body'; end if;
  return tx;
 end if;
 select id into job from public.jobs where user_id=u and request_key=k and kind='receipt' and status='completed';
 if exists(select from public.drafts where user_id=u and job_id=job and status='cancelled') then raise exception 'cancelled'; end if;
 if total is null or total not between 0 and 999999999 or jsonb_typeof(p->'items') is distinct from 'array'
 or jsonb_array_length(p->'items') not between 1 and 30 or length(p::text)>65536 then raise exception 'invalid'; end if;
 insert into public.drafts(user_id,job_id,kind,payload,status) values(u,job,'receipt',p,'confirmed') returning id into draft;
 insert into public.transactions(user_id,draft_id,kind,merchant,total_krw,transaction_date,idempotency_key,request_hash)
 values(u,draft,'expense',p->>'merchant',total,(p->>'day')::date,k,md5(p::text)) returning id into tx;
 for x in select jsonb_array_elements(p->'items') loop
  amt:=(x->>'amount')::bigint; n:=(x->>'quantity')::numeric;
  if nullif(trim(x->>'name'),'') is null or n is null or n not between 0.001 and 999999 or n<>round(n,3)
   or nullif(trim(x->>'unit'),'') is null then raise exception 'invalid'; end if;
  subtotal:=subtotal+amt;
  insert into public.transaction_items(user_id,transaction_id,original_name,normalized_name,category,quantity,unit,amount_krw,is_inventory)
  values(u,tx,x->>'original',x->>'name',case when (x->>'food')::boolean then 'food' else 'other' end,
    n,x->>'unit',amt,(x->>'stock')::boolean) returning id into item;
  if (x->>'stock')::boolean then
   insert into public.inventory_lots(user_id,transaction_item_id,ingredient_name,unit,storage_location,purchased_at,expiry_date,expiry_type)
    values(u,item,x->>'name',x->>'unit',x->>'location',(p->>'day')::date,
      (x->>'expiry_date')::date,
      case when x->>'expiry_date' is null then null
           when x->>'expiry_type' in ('estimate','check') then x->>'expiry_type'
           else 'label' end) returning id into lot;
   insert into public.inventory_movements(user_id,lot_id,kind,quantity_delta,reason,idempotency_key)
    values(u,lot,'in',n,'receipt',item);
  end if;
 end loop;
 if total is distinct from subtotal then raise exception 'sum_mismatch'; end if;
 return tx;
end $$;

create or replace function team5_stock.correct(p jsonb) returns numeric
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
     or (row_lot.unit<>'보유분' and new_unit<>row_lot.unit and
         (new_unit='보유분' or row_lot.transaction_item_id is not null or
          exists(select from public.inventory_movements where user_id=u and lot_id=row_lot.id and kind in ('use','discard'))))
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
    expiry_date=label_date,expiry_type=case
      when label_date is null then null
      when label_date = row_lot.expiry_date then row_lot.expiry_type
      else 'label' end,revision=k
    where user_id=u and id=row_lot.id;
  return target;
end $$;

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
 and not exists(select from public.drafts d where d.user_id=me.u and d.job_id=j.id and d.status='cancelled')
 order by j.created_at desc limit 1)) from me
$$;
