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
    expiry_date=label_date,expiry_type=case when label_date is not null then 'label' end,revision=k
    where user_id=u and id=row_lot.id;
  return target;
end $$;
