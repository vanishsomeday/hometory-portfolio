begin;
do $test$ declare acc record; begin
 for acc in select id,email,raw_app_meta_data->'team5' team from auth.users where email in ('demo@team5.example.invalid','dev@team5.example.invalid') loop
 perform set_config('request.jwt.claims',jsonb_build_object('sub',acc.id,'email',acc.email,'app_metadata',jsonb_build_object('team5',acc.team))::text,true);
 set local role authenticated;
 insert into public.jobs(user_id,kind,request_key,request_hash,status)
 select auth.uid(),case when i%2=0 then 'receipt' else 'chat' end,gen_random_uuid(),repeat('0',64),'running' from generate_series(1,12) i;
 if (select count(*) from public.jobs where user_id=auth.uid() and request_hash=repeat('0',64))<12 then raise exception 'limit_test_failed'; end if;
 reset role;
 end loop;
end $test$;
select count(distinct user_id) tested_accounts, count(*) accepted_test_jobs from public.jobs where request_hash=repeat('0',64);
rollback;
