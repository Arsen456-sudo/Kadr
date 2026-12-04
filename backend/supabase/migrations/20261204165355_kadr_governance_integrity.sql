create or replace function private.enforce_account_restriction() returns trigger language plpgsql security definer set search_path='' as $$
declare scope text; actor uuid:=auth.uid();
begin
 if actor is null then return new; end if;
 scope:=case tg_table_name when 'posts' then 'publishing' when 'assets' then 'account' when 'comments' then 'comments'
 when 'messages' then 'messaging' when 'profiles' then 'account' when 'account_state' then 'account' else 'interactions' end;
 if private.restricted(actor,scope) then raise exception 'Account action restricted' using errcode='42501'; end if;
 if tg_table_name='posts' and tg_op='UPDATE' then
  if private.post_hidden(old.id) then raise exception 'Moderated post must be appealed before editing' using errcode='42501'; end if;
 end if;
 return new;
end; $$;
create function private.publish_role_change() returns trigger language plpgsql security definer set search_path='' as $$
declare account uuid:=case when tg_op='DELETE' then old.user_id else new.user_id end; profile jsonb;
begin
 select data into profile from public.profiles where id=account;
 if found then perform private.emit_sync(account,'profile',account::text,profile||jsonb_build_object('accountRole',private.account_role(account))); end if;
 return case when tg_op='DELETE' then old else new end;
end; $$;
revoke all on function private.publish_role_change() from public,anon,authenticated;
create trigger publish_role_change after insert or update or delete on public.account_roles for each row execute function private.publish_role_change();
insert into public.app_appearance_items(platform,kind,key) select p,'accent',k from unnest(array['ios','android']) p cross join unnest(array['peach','mint','violet','blue','rose']) k;
insert into public.app_appearance_items(platform,kind,key,enabled) select p,'seasonal',k,false from unnest(array['ios','android']) p cross join unnest(array['winter','spring','summer','autumn']) k;
create function private.validate_release_notes() returns trigger language plpgsql set search_path='' as $$
declare value jsonb;
begin
 if jsonb_array_length(new.summary)>12 or jsonb_array_length(new.sections)>30 then raise exception 'Release notes too long'; end if;
 for value in select jsonb_array_elements(new.summary) loop
  if jsonb_typeof(value)<>'string' then raise exception 'Summary must contain strings'; end if;
 end loop;
 for value in select jsonb_array_elements(new.sections) loop
  if jsonb_typeof(value)<>'object' or jsonb_typeof(value->'title') is distinct from 'string' or jsonb_typeof(value->'detail') is distinct from 'string' then raise exception 'Invalid release section'; end if;
 end loop;
 return new;
end; $$;
revoke all on function private.validate_release_notes() from public,anon,authenticated;
create trigger validate_release_notes before insert or update on public.app_releases for each row execute function private.validate_release_notes();
-- Publish the current role decoration without changing profile ownership or data.
update public.account_roles set updated_at=now() where role='owner';
