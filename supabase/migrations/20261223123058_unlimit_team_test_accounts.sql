-- The two pre-created development accounts can test without a local daily quota.
-- Team approval and row ownership are still enforced by the existing RLS policies.
create or replace function team5_private.reserve_chat() returns trigger
language plpgsql set search_path='' as $$
begin
 if new.kind in ('chat','receipt') then
   if new.user_id=auth.uid()
      and auth.jwt()->'app_metadata'->>'team5'='true'
      and auth.jwt()->>'email' in ('demo@team5.example.invalid','dev@team5.example.invalid') then
     return new;
   end if;
   perform pg_advisory_xact_lock(hashtext(new.user_id::text));
   if (select count(*) from public.jobs where user_id=new.user_id and kind in ('chat','receipt')
       and created_at >= date_trunc('day',now(),'Asia/Seoul')) >= 10 then
     raise exception 'chat_limit';
   end if;
 end if;
 return new;
end $$;
