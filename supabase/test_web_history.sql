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
  t uuid:=gen_random_uuid(); r uuid:=gen_random_uuid(); recipe uuid:=gen_random_uuid();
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
  assert public.save_web_turn(t,recipe,'한 가지 추천',
    '{"type":"recipe","message":"메뉴","data":{"recipe":{"title":"덮밥"}}}',null);
  assert not public.save_web_turn(t,recipe,null,null,'없는 메뉴');
  assert public.save_web_turn(t,recipe,null,null,'덮밥');
  assert exists(select from public.web_turns() where request_id=recipe and selected='덮밥');
  perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('test.b'),'app_metadata',jsonb_build_object('team5',true))::text,true);
  assert not exists(select from public.web_turns() where thread=t);
  assert public.remove_web_thread(t); -- another account must not lose its records
  assert not public.save_web_turn(t,r,null,null,'두 번째');
  begin
    perform public.save_web_turn(t,gen_random_uuid(),'다른 계정',c,null);
    raise exception 'foreign write succeeded';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('test.a'))::text,true);
  assert not exists(select from public.web_turns() where thread=t);
  begin
    perform public.save_web_turn(t,gen_random_uuid(),'팀 외부',c,null);
    raise exception 'non-team write succeeded';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
-- Seed a separate long room and a stored household fact for the retention boundary.
do $$
declare
  u uuid:=current_setting('test.b')::uuid;
  t uuid:=gen_random_uuid(); oldest uuid:=gen_random_uuid(); r uuid:=gen_random_uuid();
  c jsonb:='{"type":"chat","message":"답변"}';
  cursor_id uuid;
begin
  perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'app_metadata',jsonb_build_object('team5',true))::text,true);
  insert into public.memories(user_id,memory_type,category,memory_key,value,source_type)
    values(u,'preference','meal','test_tools','{"오븐":"있음"}','chat');
  insert into public.jobs(user_id,kind,status,request_key,request_hash,result)
    values(u,'chat','completed',r,repeat('a',64),c);
  set local role authenticated;
  for i in 1..101 loop
    assert public.save_web_turn(t,gen_random_uuid(),'질문 '||i,c,null);
  end loop;
  assert (select count(*) from public.web_threads())=1;
  assert (select count(*) from public.web_turns(t))=100;
  select request_id into cursor_id from public.web_turns(t) offset 99 limit 1;
  assert (select count(*) from public.web_turns(t,cursor_id) where question='질문 1')=1;
  assert public.save_web_turn(oldest,r,'오래된 방',c,null);
  for i in 1..98 loop
    assert public.save_web_turn(gen_random_uuid(),gen_random_uuid(),'새 방',c,null);
  end loop;
  assert (select count(*) from public.web_threads())=100;
  assert exists(select from public.web_turns(oldest));
  assert public.save_web_turn(t,gen_random_uuid(),'이어 쓰기',c,null);
  assert public.save_web_turn(gen_random_uuid(),gen_random_uuid(),'101번째 방',c,null);
  assert (select count(*) from public.conversations)=100;
  assert (select count(*) from public.messages where conversation_id=t)=204;
  assert not exists(select from public.messages where conversation_id=oldest);
  assert exists(select from public.jobs where request_key=r and result is null and error_code='history_removed');
  assert public.remove_web_thread(t);
  assert public.remove_web_thread(t); -- retry after a lost response
  assert not exists(select from public.messages where conversation_id=t);
  assert not exists(select from public.conversations where id=t);
  assert (select count(*) from public.web_threads())=99;
  assert exists(select from public.memories where memory_key='test_tools' and value->>'오븐'='있음');
  perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('test.a'),'app_metadata',jsonb_build_object('team5',true))::text,true);
  assert (select count(*) from public.web_threads())=1;
  assert (select count(*) from public.web_turns())=2;
end $$;
rollback;
