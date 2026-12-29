-- Chat facts and the manually edited meal_v1 settings have separate lifetimes.
create unique index chat_memory_owner on public.memories(user_id)
where category='household' and memory_key='chat_v1';

-- Run with chat and preference writes paused. Carry over only the temporary
-- namespace and preserve all manually entered fields, including the budget.
lock table public.memories in share row exclusive mode;
insert into public.memories(user_id,category,memory_key,memory_type,source_type,verification_status,value)
select user_id,'household','chat_v1','preference','chat','inferred',value->'_chat_v1'
from public.memories where category='meal' and memory_key='meal_v1'
  and jsonb_typeof(value->'_chat_v1')='object';
update public.memories set value=value-'_chat_v1'
where category='meal' and memory_key='meal_v1' and value ? '_chat_v1';

create function public.chat_profile() returns jsonb
language sql stable security definer set search_path='' as $$
  select coalesce((select value from public.memories
    where user_id=team5_private.owner_id() and category='household' and memory_key='chat_v1'), '{}'::jsonb)
$$;

-- Compare and swap so a stale device cannot restore a concurrent deletion.
create function public.replace_chat_profile(previous jsonb, replacement jsonb)
returns boolean language plpgsql security definer set search_path='' as $$
declare u uuid:=team5_private.owner_id();
begin
  if jsonb_typeof(replacement) is distinct from 'object' or length(replacement::text)>1500
    or (select count(*) from jsonb_object_keys(replacement))>24
    or exists(select from jsonb_each(replacement) where key !~ '^[가-힣]{1,16}$'
      or jsonb_typeof(value)<>'string' or value#>>'{}' !~ '^[가-힣]{1,10}$')
  then raise exception 'invalid profile'; end if;
  perform pg_advisory_xact_lock(hashtextextended('chat_v1:'||u::text,0));
  if public.chat_profile() is distinct from previous then return false; end if;
  if replacement='{}' then
    delete from public.memories where user_id=u and category='household' and memory_key='chat_v1';
  else
    insert into public.memories(user_id,category,memory_key,memory_type,source_type,verification_status,value)
    values(u,'household','chat_v1','preference','chat','inferred',replacement)
    on conflict(user_id) where category='household' and memory_key='chat_v1'
    do update set value=excluded.value, updated_at=now();
  end if;
  return true;
end $$;
revoke all on function public.chat_profile(), public.replace_chat_profile(jsonb,jsonb) from public,anon;
grant execute on function public.chat_profile(), public.replace_chat_profile(jsonb,jsonb) to authenticated;
