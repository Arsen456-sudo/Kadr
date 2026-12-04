alter table public.app_release_policy add constraint minimum_not_after_latest
 check(string_to_array(minimum_version,'.')::int[] <= string_to_array(latest_version,'.')::int[]);
create function private.profile_role(profile_id uuid) returns text language sql stable security definer set search_path='' as $$
 select case when exists(select 1 from public.profiles where id=profile_id) then private.account_role(profile_id) else 'user' end;
$$;
revoke all on function private.profile_role(uuid) from public;
grant execute on function private.profile_role(uuid) to anon,authenticated;
create function public.profile_role(profile_id uuid) returns text language sql stable security invoker set search_path='' as $$ select private.profile_role(profile_id); $$;
revoke all on function public.profile_role(uuid) from public;
grant execute on function public.profile_role(uuid) to anon,authenticated;
create function private.operator_state() returns jsonb language plpgsql security definer set search_path='' as $$
declare rank int:=private.role_rank();
begin
 if auth.uid() is null or rank<20 then raise exception 'Staff role required' using errcode='42501'; end if;
 return jsonb_build_object('role',private.account_role(),'queue',private.governance('{"op":"queue"}'),
 'policies',case when rank>=30 then coalesce((select jsonb_agg(to_jsonb(p)) from public.app_release_policy p),'[]'::jsonb) else '[]'::jsonb end,
 'appearance',case when rank>=30 then coalesce((select jsonb_agg(to_jsonb(a)) from public.app_appearance_items a),'[]'::jsonb) else '[]'::jsonb end,
 'roles',case when rank>=40 then coalesce((select jsonb_agg(to_jsonb(r)) from public.account_roles r),'[]'::jsonb) else '[]'::jsonb end);
end; $$;
revoke all on function private.operator_state() from public,anon;
grant execute on function private.operator_state() to authenticated;
create function public.operator_state() returns jsonb language sql security invoker set search_path='' as $$ select private.operator_state(); $$;
revoke all on function public.operator_state() from public,anon;
grant execute on function public.operator_state() to authenticated;
