-- Existing RLS read policies remain in force. No table write grants.
create function team5_private.save_web_turn(
  p_thread uuid, p_request uuid, p_question text, p_card jsonb, p_selected text
) returns boolean language plpgsql security definer set search_path = '' as $$
declare
  u uuid := team5_private.owner_id();
  question_id uuid;
  expired uuid;
  activity timestamptz;
begin
  if p_selected is not null then
    update public.messages m
       set metadata=jsonb_set(metadata, '{selected}', to_jsonb(p_selected))
     where m.id=p_request and m.user_id=u and m.conversation_id=p_thread
       and m.role='assistant' and m.intent='web_v1'
       and (exists (select from jsonb_array_elements(m.metadata->'card'->'data'->'options') x
                     where x->>'label'=p_selected)
            or (m.response_type='recipe' and m.metadata#>>'{card,data,recipe,title}'=p_selected));
    return found;
  end if;
  if p_thread is null or p_request is null
     or coalesce(length(btrim(p_question)),0) not between 1 and 400
     or jsonb_typeof(p_card) is distinct from 'object'
     or coalesce(length(p_card->>'message'),0) not between 1 and 2000
     or octet_length(p_card::text)>65536
  then raise exception 'invalid turn'; end if;

  -- Serialize retention and retries even when two tabs finish at the same time.
  perform pg_advisory_xact_lock(hashtextextended('web_account:' || u::text,0));
  perform pg_advisory_xact_lock(hashtextextended('web_turn:' || p_request::text,0));
  if exists (select from public.messages where id=p_request) then
    return exists (select from public.messages a join public.messages q
      on q.user_id=a.user_id and q.conversation_id=a.conversation_id and q.id::text=a.metadata->>'question_id'
      where a.user_id=u and a.id=p_request and a.conversation_id=p_thread
      and a.intent='web_v1' and q.content=p_question and a.metadata->'card'=p_card);
  end if;
  activity := clock_timestamp();
  insert into public.conversations(id,user_id,title,updated_at)
    values(p_thread,u,left(p_question,80),activity)
  on conflict(id) do update set updated_at=excluded.updated_at
    where conversations.user_id=u and exists (
      select from public.messages m where m.user_id=u and m.conversation_id=p_thread and m.intent='web_v1'
    );
  if not found then raise insufficient_privilege; end if;
  insert into public.messages(user_id,conversation_id,role,content,intent)
    values(u,p_thread,'user',p_question,'web_v1') returning id into question_id;
  insert into public.messages(id,user_id,conversation_id,role,content,intent,response_type,metadata,created_at)
    values(p_request,u,p_thread,'assistant',p_card->>'message','web_v1',p_card->>'type',
      jsonb_build_object('question_id',question_id,'card',p_card),activity);

  -- Count rooms, never messages. Leave all other clients and household records alone.
  for expired in
    select c.id from public.conversations c
    where c.user_id=u and exists (
      select from public.messages m where m.user_id=u and m.conversation_id=c.id
        and m.intent='web_v1' and m.role='assistant')
    order by c.updated_at desc,c.id desc offset 100
  loop
    -- Preserve usage and idempotency records without keeping a replayable answer.
    update public.jobs j set result=null, error_code='history_removed'
      from public.messages a
      where a.user_id=u and a.conversation_id=expired and a.intent='web_v1'
        and a.role='assistant' and j.user_id=u and j.kind='chat'
        and j.request_key=a.id and j.result=a.metadata->'card';
    delete from public.messages
      where user_id=u and conversation_id=expired and intent='web_v1';
    delete from public.conversations c where c.user_id=u and c.id=expired
      and not exists (select from public.messages m where m.user_id=u and m.conversation_id=expired);
  end loop;
  return true;
end $$;

-- The SQL body is bound at creation. No USAGE grant on the private schema.
create function public.save_web_turn(
  p_thread uuid, p_request uuid, p_question text, p_card jsonb, p_selected text
) returns boolean language sql security invoker set search_path=''
return team5_private.save_web_turn(p_thread,p_request,p_question,p_card,p_selected);

create function public.web_threads() returns table(thread uuid, title text)
language sql stable security invoker set search_path='' as $$
  select c.id,c.title from public.conversations c
    where c.user_id=(select auth.uid()) and (select auth.jwt()->'app_metadata'->>'team5')='true'
      and exists (select from public.messages m where m.user_id=c.user_id and m.conversation_id=c.id
                  and m.intent='web_v1' and m.role='assistant')
    order by c.updated_at desc,c.id desc limit 100
$$;

create function public.web_turns(p_thread uuid default null, p_before uuid default null) returns table(
  thread uuid, request_id uuid, title text, question text, card jsonb, selected text
) language sql stable security invoker set search_path='' as $$
  select a.conversation_id,a.id,c.title,q.content,a.metadata->'card',a.metadata->>'selected'
    from public.messages a
    join public.conversations c on c.user_id=a.user_id and c.id=a.conversation_id
    join public.messages q on q.user_id=a.user_id and q.conversation_id=a.conversation_id
      and q.id=(a.metadata->>'question_id')::uuid and q.role='user'
    where a.user_id=(select auth.uid()) and (select auth.jwt()->'app_metadata'->>'team5')='true'
      and a.intent='web_v1' and a.role='assistant'
      and (p_thread is null or a.conversation_id=p_thread)
      and (p_before is null or (a.created_at,a.id) < (
        select b.created_at,b.id from public.messages b
        where b.user_id=(select auth.uid()) and b.id=p_before and b.intent='web_v1' and b.role='assistant'))
    order by a.created_at desc,a.id desc limit 100
$$;
revoke all on function team5_private.save_web_turn(uuid,uuid,text,jsonb,text),
  public.save_web_turn(uuid,uuid,text,jsonb,text), public.web_threads(), public.web_turns(uuid,uuid) from public,anon;
grant execute on function team5_private.save_web_turn(uuid,uuid,text,jsonb,text),
  public.save_web_turn(uuid,uuid,text,jsonb,text), public.web_threads(), public.web_turns(uuid,uuid) to authenticated;
