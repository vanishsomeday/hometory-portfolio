begin;
do $$
declare k uuid:=gen_random_uuid(); a jsonb:='[{"kind":"add","name":"두부","unit":"모","quantity":1}]';
 b jsonb; r jsonb; uid uuid:=auth.uid(); tx uuid;
begin
 perform public.apply_stock_batch(k,a);
 perform public.apply_stock_batch(k,a);
 select jsonb_build_array(jsonb_build_object('name','두부','quantity',0.5,'kind','use','unit','모','expected',1,'lot',id,'revision',revision))
 into b from public.inventory_lots where user_id=uid and ingredient_name='두부' order by created_at desc limit 1;
 begin
   perform public.apply_stock_batch(gen_random_uuid(),b||b);
   raise exception 'partial commit';
 exception when raise_exception then if sqlerrm<>'different_body' then raise; end if; end;
 begin
   perform public.apply_stock_batch(k,b);
   raise exception 'changed retry';
 exception when raise_exception then if sqlerrm<>'different_body' then raise; end if; end;
 perform public.apply_stock_batch(gen_random_uuid(),b);
 if (select sum(quantity_delta) from public.inventory_movements where lot_id=(b->0->>'lot')::uuid)<>0.5 then raise exception 'wrong balance'; end if;
 tx:=public.confirm_food(gen_random_uuid(),jsonb_build_object('merchant','테스트','day',current_date,'total',100,'items',
 '[{"name":"과일","quantity":1,"unit":"개","amount":100,"stock":false,"food":true}]'::jsonb));
 select value into r from jsonb_array_elements(public.expense_period(current_date,current_date)) where value->>'id'=tx::text;
 perform public.revise_expense(jsonb_set(jsonb_set(r,'{lines,0,amount}','200'),'{lines,0,name}','"사과"'));
 if not exists(select 1 from public.transaction_items where transaction_id=tx and normalized_name='사과') then raise exception 'bad name'; end if;
 begin
   perform public.edit_expense(r);
   raise exception 'stale edit';
 exception when raise_exception then if sqlerrm<>'different_body' then raise; end if; end;
 if (select total_krw from public.transactions where id=tx)<>200 then raise exception 'bad total'; end if;
end $$;
rollback;
