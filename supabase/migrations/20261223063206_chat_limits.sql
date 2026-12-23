-- Each verified team account can reserve ten model calls per Seoul day.
create schema if not exists team5_private;
revoke all on schema team5_private from public, anon, authenticated;
create function team5_private.reserve_chat() returns trigger language plpgsql
set search_path = '' as $$
begin
 if new.kind = 'chat' then
   perform pg_advisory_xact_lock(hashtext(new.user_id::text));
   if (select count(*) from public.jobs where user_id = new.user_id and kind = 'chat'
       and created_at >= date_trunc('day',now(),'Asia/Seoul')) >= 10 then
      raise exception 'chat_limit' using errcode='P0001';
   end if;
 end if;
 return new;
end $$;
create trigger reserve_chat before insert on public.jobs for each row execute function team5_private.reserve_chat();
alter table public.jobs add constraint chat_result_size check(kind <> 'chat' or pg_column_size(result) <= 8192);
grant insert(user_id,kind,request_key,request_hash,status),update(status,result,error_code,completed_at) on public.jobs to authenticated;
create policy begin_job on public.jobs for insert to authenticated
 with check(user_id=(select auth.uid()) and kind='chat' and status='running'
 and length(request_hash)=64 and (select auth.jwt()->'app_metadata'->>'team5')='true');
create policy finish_job on public.jobs for update to authenticated
 using(user_id=(select auth.uid()) and kind='chat' and status='running')
 with check(user_id=(select auth.uid()) and kind='chat' and status in ('completed','failed'));
grant insert(user_id,job_id,provider,model,input_tokens,output_tokens,latency_ms,status) on public.ai_usage_logs to authenticated;
create unique index one_log_per_job on public.ai_usage_logs(user_id,job_id);
create policy log_own_job on public.ai_usage_logs for insert to authenticated
 with check(user_id=(select auth.uid()) and job_id is not null and length(model)<80 and provider='openai' and status in ('completed','failed'));
