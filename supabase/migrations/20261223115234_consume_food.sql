create function public.consume_food(lot uuid,k uuid,amount numeric) returns numeric
language plpgsql security definer set search_path='' as $$
declare u uuid:=team5_private.owner_id(); balance numeric; previous public.inventory_movements; unit_name text;
begin
 perform pg_advisory_xact_lock(hashtext(u::text));
 select unit into unit_name from public.inventory_lots where user_id=u and id=lot for update;
 if not found then raise exception 'missing_lot'; end if;
 select sum(quantity_delta) into balance from public.inventory_movements where user_id=u and lot_id=lot;
 select * into previous from public.inventory_movements where user_id=u and idempotency_key=k;
 if found then
   if previous.lot_id<>lot or previous.quantity_delta is distinct from -amount or previous.kind<>'use' then raise exception 'different_body'; end if;
   return balance;
 end if;
 if balance is null or amount is null or amount<=0 or amount>balance or amount<>round(amount,3)
 or (unit_name='보유분' and amount<>balance) then raise exception 'invalid_amount'; end if;
 insert into public.inventory_movements(user_id,lot_id,kind,quantity_delta,idempotency_key,reason)
 values(u,lot,'use',-amount,k,'사용 확인');
 return balance-amount;
end $$;
revoke all on function public.consume_food(uuid,uuid,numeric) from public,anon;
grant execute on function public.consume_food(uuid,uuid,numeric) to authenticated;
