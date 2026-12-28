-- Reuse the existing owner, version, full-line and total checks in the same transaction.
create function public.revise_expense(p jsonb) returns boolean
language plpgsql security definer set search_path='' as $$
declare u uuid:=team5_private.owner_id(); changed int;
begin
  if exists(select 1 from jsonb_array_elements(p->'lines') x
            where coalesce(length(trim(x->>'name')),0) not between 1 and 80)
    then raise exception 'invalid_amount'; end if;
  perform public.edit_expense(p);
  update public.transaction_items i set normalized_name=trim(l.name)
    from jsonb_to_recordset(p->'lines') l(id uuid,name text)
    where i.id=l.id and i.user_id=u and i.transaction_id=(p->>'id')::uuid;
  get diagnostics changed=row_count;
  if changed<>jsonb_array_length(p->'lines') then raise exception 'invalid_amount'; end if;
  return true;
end $$;
revoke all on function public.revise_expense(jsonb) from public,anon;
grant execute on function public.revise_expense(jsonb) to authenticated;
