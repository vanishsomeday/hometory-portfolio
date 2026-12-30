-- Serialize with archive retention. Only remove this caller's web conversation.
create function team5_private.remove_web_thread(p_thread uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  u uuid := team5_private.owner_id();
begin
  perform pg_advisory_xact_lock(hashtextextended('web_account:' || u::text,0));
  update public.jobs j set result=null, error_code='history_removed'
    from public.messages a
    where a.user_id=u and a.conversation_id=p_thread and a.intent='web_v1'
      and a.role='assistant' and j.user_id=u and j.kind='chat'
      and j.request_key=a.id and j.result=a.metadata->'card';
  delete from public.messages
    where user_id=u and conversation_id=p_thread and intent='web_v1';
  if found then
    delete from public.conversations c where c.user_id=u and c.id=p_thread
      and not exists (select from public.messages m where m.conversation_id=p_thread);
  end if;
  return true;
end $$;

create function public.remove_web_thread(p_thread uuid)
returns boolean language sql security invoker set search_path=''
return team5_private.remove_web_thread(p_thread);

revoke all on function team5_private.remove_web_thread(uuid), public.remove_web_thread(uuid) from public, anon;
grant execute on function team5_private.remove_web_thread(uuid), public.remove_web_thread(uuid) to authenticated;
