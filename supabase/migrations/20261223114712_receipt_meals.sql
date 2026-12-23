-- Both kinds share the original per-account allowance. Serialize reservations.
create or replace function team5_private.reserve_chat() returns trigger language plpgsql
set search_path = '' as $$
begin
 if new.kind in ('chat','receipt') then
   perform pg_advisory_xact_lock(hashtext(new.user_id::text));
   if (select count(*) from public.jobs where user_id=new.user_id and kind in ('chat','receipt')
     and created_at >= date_trunc('day',now(),'Asia/Seoul')) >= 10 then
     raise exception 'chat_limit';
   end if;
 end if;
 return new;
end $$;
create policy receipt_start on public.jobs for insert to authenticated with check
 (user_id=(select auth.uid()) and kind='receipt' and status='running' and length(request_hash)=64
 and (select auth.jwt()->'app_metadata'->>'team5')='true');
create policy receipt_finish on public.jobs for update to authenticated
 using(user_id=(select auth.uid()) and kind='receipt' and status='running')
 with check(user_id=(select auth.uid()) and kind='receipt' and status in ('completed','failed')
 and coalesce(pg_column_size(result),0)<=65536);

create function team5_private.owner_id() returns uuid language plpgsql stable set search_path='' as $$
begin
 if auth.uid() is null or (auth.jwt()->'app_metadata'->>'team5') is distinct from 'true'
 then raise insufficient_privilege; end if;
 return auth.uid();
end $$;

create function public.food_home() returns jsonb language sql stable security definer set search_path='' as $$
 with me as (select team5_private.owner_id() u, date_trunc('week',now() at time zone 'Asia/Seoul')::date monday),
 stock as (
 select l.id,l.ingredient_name as name,l.unit,l.storage_location as location,sum(m.quantity_delta) quantity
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

create unique index meal_owner on public.memories(user_id) where memory_key='meal_v1' and category='meal';
create function public.meal_memory(p jsonb) returns void language plpgsql security definer set search_path='' as $$
declare u uuid:=team5_private.owner_id();
begin
 if jsonb_typeof(p) is distinct from 'object' or length(p::text)>2000 then raise exception 'invalid'; end if;
 if p='{}' then
  delete from public.memories where user_id=u and memory_key='meal_v1' and category='meal';
 else
  insert into public.memories(user_id,memory_key,category,memory_type,source_type,verification_status,value)
  values(u,'meal_v1','meal','preference','user','confirmed',p)
  on conflict(user_id) where memory_key='meal_v1' and category='meal' do update set value=excluded.value,updated_at=now();
 end if;
end $$;

create function public.confirm_food(k uuid,p jsonb) returns uuid language plpgsql security definer set search_path='' as $$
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
   insert into public.inventory_lots(user_id,transaction_item_id,ingredient_name,unit,storage_location,purchased_at)
    values(u,item,x->>'name',x->>'unit',x->>'location',(p->>'day')::date) returning id into lot;
   insert into public.inventory_movements(user_id,lot_id,kind,quantity_delta,reason,idempotency_key)
    values(u,lot,'in',n,'receipt',item);
  end if;
 end loop;
 if total is distinct from subtotal then raise exception 'sum_mismatch'; end if;
 return tx;
end $$;

create function public.dismiss_food(k uuid) returns void language plpgsql security definer set search_path='' as $$
declare u uuid:=team5_private.owner_id();
begin
 perform pg_advisory_xact_lock(hashtext(u::text));
 insert into public.drafts(user_id,job_id,kind,payload,status)
 select u,id,'receipt','{}','cancelled' from public.jobs where user_id=u and kind='receipt' and request_key=k
 on conflict(job_id) do nothing;
end $$;

revoke all on function public.food_home(), public.confirm_food(uuid,jsonb), public.meal_memory(jsonb), public.dismiss_food(uuid) from public,anon;
grant execute on function public.food_home(), public.confirm_food(uuid,jsonb), public.meal_memory(jsonb), public.dismiss_food(uuid) to authenticated;
