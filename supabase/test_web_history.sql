-- Run on an isolated database with two test users. Leave no data behind.
begin;
do $$
declare a uuid; b uuid;
begin
  select id into strict a from auth.users order by id limit 1;
  select id into strict b from auth.users where id<>a order by id limit 1;
  perform set_config('test.a',a::text,true);
  perform set_config('test.b',b::text,true);
end $$;
set local role authenticated;
do $$
declare
  t uuid:=gen_random_uuid(); r uuid:=gen_random_uuid();
  c jsonb:='{"type":"comparison","message":"선택","data":{"options":[{"label":"두 번째"}]}}';
begin
  perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('test.a'),'app_metadata',jsonb_build_object('team5',true))::text,true);
  assert public.save_web_turn(t,r,'질문',c,null);
  assert public.save_web_turn(t,r,'질문',c,null);
  assert not public.save_web_turn(t,r,'다른 질문',c,null);
  assert not public.save_web_turn(t,r,null,null,'없는 선택');
  assert public.save_web_turn(t,r,null,null,'두 번째');
  assert (select count(*) from public.web_turns() where thread=t and selected='두 번째' and question='질문')=1;
  assert (select count(*) from public.messages where conversation_id=t)=2;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('test.b'),'app_metadata',jsonb_build_object('team5',true))::text,true);
  assert not exists(select from public.web_turns() where thread=t);
  assert not public.save_web_turn(t,r,null,null,'두 번째');
  begin
    perform public.save_web_turn(t,gen_random_uuid(),'다른 계정',c,null);
    raise exception 'foreign write succeeded';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('test.a'))::text,true);
  begin
    perform public.save_web_turn(t,gen_random_uuid(),'팀 외부',c,null);
    raise exception 'non-team write succeeded';
  exception when insufficient_privilege then null; end;
end $$;
rollback;
