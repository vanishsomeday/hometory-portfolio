-- Store the confirmed change separately from read-only AI proposals.
create table team5_private.stock_batches (
 owner uuid references auth.users on delete cascade, request_id uuid, payload jsonb not null,
 created_at timestamptz default now(), primary key(owner,request_id)
);
revoke all on team5_private.stock_batches from public,anon,authenticated;

create function public.apply_stock_batch(k uuid,p jsonb) returns boolean
language plpgsql security definer set search_path='' as $$
declare
 u uuid:=team5_private.owner_id(); previous jsonb; x jsonb; lot uuid;
 n numeric; balance numeric; item public.inventory_lots; label text; measure text;
begin
 perform pg_advisory_xact_lock(hashtext(u::text));
 select payload into previous from team5_private.stock_batches where owner=u and request_id=k;
 if found then
   if previous is distinct from p then raise exception 'different_body'; end if;
   return true;
 end if;
 if jsonb_typeof(p) is distinct from 'array' or jsonb_array_length(p) not between 1 and 30
    or length(p::text)>32768 then raise exception 'invalid_amount'; end if;
 insert into team5_private.stock_batches(owner,request_id,payload) values(u,k,p);
 for x in select jsonb_array_elements(p) loop
   n:=(x->>'quantity')::numeric;
   label:=trim(x->>'name'); measure:=trim(x->>'unit');
   if n is null or n not between 0.001 and 999999 or n<>round(n,3)
      or coalesce(length(label),0) not between 1 and 60 or coalesce(length(measure),0) not between 1 and 20
      then raise exception 'invalid_amount'; end if;
   if x->>'kind'='add' then
     insert into public.inventory_lots(user_id,ingredient_name,unit,storage_location,purchased_at,expiry_date,expiry_type)
       values(u,label,measure,left(x->>'location',30),(now() at time zone 'Asia/Seoul')::date,
        (x->>'expiry_date')::date,case when x->>'expiry_date' is null then null
         when x->>'estimated'='true' then 'estimate' else 'label' end) returning id into lot;
   elsif x->>'kind'='use' then
     lot:=(x->>'lot')::uuid;
     select * into item from public.inventory_lots where user_id=u and id=lot for update;
     if not found or item.revision is distinct from (x->>'revision')::uuid
       or item.unit<>measure or item.ingredient_name<>label then raise exception 'different_body'; end if;
     select sum(quantity_delta) into balance from public.inventory_movements where user_id=u and lot_id=lot;
     if balance is null or balance is distinct from (x->>'expected')::numeric or balance<n
       or (measure='보유분' and n<>balance) then raise exception 'invalid_amount'; end if;
     update public.inventory_lots set revision=gen_random_uuid() where id=lot and user_id=u;
     n:=-n;
   else raise exception 'invalid_amount'; end if;
   insert into public.inventory_movements(user_id,lot_id,kind,quantity_delta,idempotency_key,reason)
   values(u,lot,case when n>0 then 'in' else 'use' end,n,gen_random_uuid(),'토리 확인');
 end loop;
 return true;
end $$;

alter table public.transactions add column fixed boolean not null default false,
 add column edit_id uuid not null default gen_random_uuid();

create function public.expense_period(first_day date,last_day date) returns jsonb
language sql stable security definer set search_path='' as $$
 select coalesce(jsonb_agg(jsonb_build_object('id',t.id,'edit_id',t.edit_id,'merchant',coalesce(t.merchant,'구매'),
  'day',t.transaction_date,'fixed',t.fixed,'lines',(select jsonb_agg(jsonb_build_object('id',i.id,
  'name',i.normalized_name,'amount',i.amount_krw,'food',i.category='food') order by i.id)
  from public.transaction_items i where i.user_id=t.user_id and i.transaction_id=t.id))
  order by t.transaction_date desc,t.created_at desc),'[]'::jsonb)
 from public.transactions t where t.user_id=team5_private.owner_id() and kind='expense'
 and t.transaction_date between first_day and last_day and last_day-first_day between 0 and 366
$$;

create function public.edit_expense(p jsonb) returns boolean
language plpgsql security definer set search_path='' as $$
declare u uuid:=team5_private.owner_id(); tx uuid:=(p->>'id')::uuid; total bigint; changed int;
begin
 perform pg_advisory_xact_lock(hashtext(u::text));
 perform 1 from public.transactions where user_id=u and id=tx and kind='expense' and edit_id=(p->>'edit_id')::uuid for update;
 if not found then raise exception 'different_body'; end if;
 if nullif(trim(p->>'merchant'),'') is null or length(p->>'merchant')>60
 or jsonb_array_length(p->'lines') not between 1 and 30 then raise exception 'invalid_amount'; end if;
 update public.transaction_items i set amount_krw=l.amount,
 category=case when l.food then 'food' else 'other' end
 from jsonb_to_recordset(p->'lines') l(id uuid,amount bigint,food boolean)
 where i.id=l.id and i.transaction_id=tx and i.user_id=u and l.amount between 0 and 999999999;
 get diagnostics changed=row_count;
 select sum(amount_krw) into total from public.transaction_items where transaction_id=tx and user_id=u;
 if total is null or total>999999999 or changed<>jsonb_array_length(p->'lines')
 or changed<>(select count(*) from public.transaction_items where transaction_id=tx and user_id=u)
 then raise exception 'invalid_amount'; end if;
 update public.transactions set total_krw=total,merchant=trim(p->>'merchant'),fixed=(p->>'fixed')::boolean,
 transaction_date=(p->>'day')::date, edit_id=gen_random_uuid() where id=tx and user_id=u;
 return true;
end $$;
revoke all on function public.apply_stock_batch(uuid,jsonb), public.expense_period(date,date), public.edit_expense(jsonb) from public,anon;
grant execute on function public.apply_stock_batch(uuid,jsonb), public.expense_period(date,date), public.edit_expense(jsonb) to authenticated;
