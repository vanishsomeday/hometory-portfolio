begin;
do $test$
declare l uuid; usage_key uuid:=gen_random_uuid(); u uuid; k uuid:=gen_random_uuid(); t uuid; bad uuid:=gen_random_uuid(); p jsonb:='{"merchant":"검증","day":"2026-12-23","total":8000,"items":[{"name":"계란","quantity":10,"unit":"개","amount":5000,"food":true,"stock":true},{"name":"두부","quantity":1,"unit":"모","amount":3000,"food":true,"stock":true}]}';
begin
 select id into strict u from auth.users where email='dev@team5.example.invalid';
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'app_metadata',jsonb_build_object('team5',true))::text,true);
 insert into public.jobs(user_id,kind,status,request_key,request_hash,created_at)
 values(u,'receipt','completed',k,'test',now()+interval '1 second');
 if public.food_home()->>'pending' is distinct from k::text then raise exception 'missing_scan'; end if;
 insert into public.drafts(user_id,job_id,kind,payload,status)
 select u,id,'receipt',p,'confirmed' from public.jobs where user_id=u and request_key=k;
 if public.food_home()->>'pending'=k::text then raise exception 'resurfaced_scan'; end if;
 k:=gen_random_uuid();
 t:=public.confirm_food(k,p);
 if t<>public.confirm_food(k,p) or (select count(*) from public.transactions where user_id=u and idempotency_key=k)<>1 then raise exception 'duplicate'; end if;
 if (select sum(m.quantity_delta) from public.inventory_movements m join public.inventory_lots l on m.lot_id=l.id join public.transaction_items i on i.id=l.transaction_item_id where i.transaction_id=t)<>11 then raise exception 'quantity'; end if;
 begin
 perform public.confirm_food(bad,p||'{"total":9000}'::jsonb);
 raise exception 'accepted';
 exception when others then if sqlerrm<>'sum_mismatch' then raise; end if; end;
 if exists(select from public.transactions where idempotency_key=bad) then raise exception 'leak'; end if;
 select a.id into strict l from public.inventory_lots a join public.transaction_items i on a.transaction_item_id=i.id where i.transaction_id=t and a.ingredient_name='계란';
 if public.consume_food(l,usage_key,2)<>8 or public.consume_food(l,usage_key,2)<>8 then raise exception 'duplicate_use'; end if;
 begin
 perform public.consume_food(l,gen_random_uuid(),9);
 raise exception 'overdraw';
 exception when others then if sqlerrm<>'invalid_amount' then raise; end if; end;
 if not (public.food_home()->'stock' @> '[{"name":"계란","quantity":8}]'::jsonb) then raise exception 'wrong_balance'; end if;
 perform public.meal_memory('{"likes":"두부"}');
 if public.food_home()#>>'{preferences,likes}' is distinct from '두부' then raise exception 'memory'; end if;
 perform public.meal_memory('{}');
 if public.food_home()->'preferences'<>'{}'::jsonb then raise exception 'forget'; end if;
end $test$;
select true as verified;
rollback;
