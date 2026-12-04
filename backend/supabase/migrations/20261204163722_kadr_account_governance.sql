-- Roles are application data, never writable user_metadata or client claims.
create table public.account_roles (
 user_id uuid primary key references auth.users(id) on delete cascade,
 role text not null check(role in ('user','moderator','admin','owner')),
 granted_by uuid references auth.users(id) on delete set null,
 updated_at timestamptz not null default now()
);
create table public.role_invitations (
 email text primary key check(email=lower(btrim(email)) and length(email) between 3 and 254),
 role text not null check(role in ('moderator','admin','owner')),
 expires_at timestamptz not null default now()+interval '7 days',
 claimed_by uuid references auth.users(id) on delete set null,
 claimed_at timestamptz, created_at timestamptz not null default now()
);
create table public.operator_audit (
 id bigint generated always as identity primary key, actor uuid,
 action text not null, target text not null, detail jsonb not null default '{}', created_at timestamptz not null default now()
);
create index operator_audit_created_idx on public.operator_audit(created_at desc);
create function private.account_role(account uuid default auth.uid()) returns text
 language sql stable security definer set search_path='' as $$
 select coalesce((select r.role from public.account_roles r where r.user_id=account),'user'); $$;
create function private.role_rank(account uuid default auth.uid()) returns int
 language sql stable security definer set search_path='' as $$
 select case private.account_role(account) when 'owner' then 40 when 'admin' then 30 when 'moderator' then 20 else 0 end; $$;
revoke all on function private.account_role(uuid), private.role_rank(uuid) from public;
grant execute on function private.account_role(uuid), private.role_rank(uuid) to authenticated;

create table public.app_release_policy (
 platform text primary key check(platform in ('ios','android')),
 latest_version text not null check(latest_version ~ '^[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}$'),
 minimum_version text not null default '0.0.0' check(minimum_version ~ '^[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}$'),
 download_url text check(download_url is null or (download_url like 'https://%' and length(download_url)<=2048)),
 prompt_enabled boolean not null default false,
 updated_at timestamptz not null default now(),
 check(minimum_version='0.0.0' or download_url is not null)
);
insert into public.app_release_policy(platform,latest_version) values('ios','0.7.12'),('android','0.1.13');
create table public.app_releases (
 platform text not null references public.app_release_policy(platform),
 version text not null check(version ~ '^[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}$'),
 title text not null check(length(title) between 1 and 160),
 summary jsonb not null default '[]' check(jsonb_typeof(summary)='array' and octet_length(summary::text)<8000),
 sections jsonb not null default '[]' check(jsonb_typeof(sections)='array' and octet_length(sections::text)<24000),
 published boolean not null default false, updated_at timestamptz not null default now(), primary key(platform,version)
);
create table public.app_appearance_items (
 platform text not null references public.app_release_policy(platform),
 kind text not null check(kind in ('profile','qr_palette','qr_pattern','accent','seasonal')),
 key text not null check(key ~ '^[a-zA-Z0-9_-]{1,48}$'), enabled boolean not null default true,
 starts_at timestamptz, ends_at timestamptz,
 configuration jsonb not null default '{}' check(jsonb_typeof(configuration)='object' and octet_length(configuration::text)<8000),
 updated_at timestamptz not null default now(), primary key(platform,kind,key),
 check(ends_at is null or starts_at is null or ends_at>starts_at)
);
insert into public.app_appearance_items(platform,kind,key)
select p,'profile',k from unnest(array['ios','android']) p cross join unnest(array['minimal','cinema','vivid','atmosphere']) k;
insert into public.app_appearance_items(platform,kind,key)
select p,t,i::text from unnest(array['ios','android']) p cross join unnest(array['qr_palette','qr_pattern']) t cross join generate_series(0,11) i;

create table public.moderation_reports (
 id uuid primary key default gen_random_uuid(), reporter uuid not null references auth.users(id) on delete cascade,
 target_type text not null check(target_type in ('post','account')), target_id text not null check(length(target_id) between 1 and 200),
 reason text not null check(length(reason) between 3 and 1000), status text not null default 'open' check(status in ('open','reviewing','resolved','dismissed')),
 created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create unique index moderation_reports_open_idx on public.moderation_reports(reporter,target_type,target_id) where status in ('open','reviewing');
create index moderation_reports_queue_idx on public.moderation_reports(status,created_at);
create table public.account_restrictions (
 id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users(id) on delete cascade,
 scope text not null check(scope in ('account','publishing','comments','messaging','interactions')),
 reason text not null check(length(reason) between 3 and 1000), starts_at timestamptz not null default now(),
 expires_at timestamptz, revoked_at timestamptz, issued_by uuid references auth.users(id) on delete set null,
 created_at timestamptz not null default now(), check(expires_at is null or expires_at>starts_at)
);
create index account_restrictions_active_idx on public.account_restrictions(user_id,scope) where revoked_at is null;
create table public.post_moderation (
 post_id text primary key references public.posts(id) on delete cascade,
 reason text not null check(length(reason) between 3 and 1000), expires_at timestamptz, revoked_at timestamptz,
 issued_by uuid references auth.users(id) on delete set null, created_at timestamptz not null default now()
);
create index post_moderation_expiry_idx on public.post_moderation(expires_at) where revoked_at is null;
create table public.moderation_appeals (
 id uuid primary key default gen_random_uuid(), appellant uuid not null references auth.users(id) on delete cascade,
 restriction_id uuid references public.account_restrictions(id), post_id text references public.post_moderation(post_id),
 reason text not null check(length(reason) between 3 and 2000), status text not null default 'pending' check(status in ('pending','accepted','rejected')),
 response text check(length(response)<=2000), reviewed_by uuid references auth.users(id), created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 check((restriction_id is null)<>(post_id is null))
);
create unique index moderation_appeals_restriction_idx on public.moderation_appeals(appellant,restriction_id) where status='pending';
create unique index moderation_appeals_post_idx on public.moderation_appeals(appellant,post_id) where status='pending';
create index moderation_appeals_queue_idx on public.moderation_appeals(status,created_at);

create function private.restricted(account uuid, action_scope text) returns boolean
 language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.account_restrictions r where r.user_id=account and r.scope in ('account',action_scope)
 and r.revoked_at is null and r.starts_at<=now() and (r.expires_at is null or r.expires_at>now())); $$;
create function private.post_hidden(post_key text) returns boolean
 language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.post_moderation m where m.post_id=post_key and m.revoked_at is null and (m.expires_at is null or m.expires_at>now())); $$;
revoke all on function private.restricted(uuid,text),private.post_hidden(text) from public;
grant execute on function private.restricted(uuid,text),private.post_hidden(text) to anon,authenticated;
-- This function also protects direct REST and asset authorization, not only the Worker feed.
create or replace function private.can_read_post(post_key text) returns boolean
 language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.posts p where p.id=post_key and
 (p.owner=(select auth.uid()) or (not p.private and not p.draft and not private.blocked(p.owner) and not private.post_hidden(p.id)))); $$;
create policy posts_moderation on public.posts as restrictive for select to anon,authenticated
 using(owner=(select auth.uid()) or not private.post_hidden(id));

create function private.enforce_account_restriction() returns trigger language plpgsql security definer set search_path='' as $$
declare scope text; actor uuid:=auth.uid();
begin
 if actor is null then return new; end if;
 scope:=case tg_table_name when 'posts' then 'publishing' when 'assets' then 'account' when 'comments' then 'comments'
 when 'messages' then 'messaging' when 'profiles' then 'account' when 'account_state' then 'account' else 'interactions' end;
 if private.restricted(actor,scope) then raise exception 'Account action restricted' using errcode='42501'; end if;
 if tg_table_name='posts' and tg_op='UPDATE' and private.post_hidden(old.id) then raise exception 'Moderated post must be appealed before editing' using errcode='42501'; end if;
 return new;
end; $$;
revoke all on function private.enforce_account_restriction() from public,anon,authenticated;
do $$ declare t text; begin
 foreach t in array array['posts','assets','comments','messages','profiles','account_state','follows','post_likes','post_saves','comment_likes','message_reactions','comment_pins'] loop
 execute format('create trigger account_restriction_guard before insert or update on public.%I for each row execute function private.enforce_account_restriction()',t);
 end loop;
end $$;

create function private.operator_change() returns trigger language plpgsql security definer set search_path='' as $$
declare item jsonb:=case when tg_op='DELETE' then to_jsonb(old) else to_jsonb(new) end; p public.posts;
begin
 insert into public.operator_audit(actor,action,target,detail) values(auth.uid(),tg_table_name||'.'||lower(tg_op),coalesce(item->>'user_id',item->>'email',item->>'post_id',item->>'id',item->>'platform',''),item);
 if tg_table_name='post_moderation' then
  select * into p from public.posts where id=item->>'post_id';
  if found then perform private.emit_sync(p.owner,'post',p.id,case when tg_op<>'DELETE' and new.revoked_at is null and (new.expires_at is null or new.expires_at>now()) then '{"deleted":true}'::jsonb else p.data end,case when p.private or p.draft then 'owner' else 'public' end,p.id); end if;
 end if;
 return case when tg_op='DELETE' then old else new end;
end; $$;
revoke all on function private.operator_change() from public,anon,authenticated;
do $$ declare t text; begin
 foreach t in array array['account_roles','role_invitations','app_release_policy','app_releases','app_appearance_items','moderation_reports','account_restrictions','post_moderation','moderation_appeals'] loop
 execute format('alter table public.%I enable row level security',t);
 execute format('revoke all on public.%I from anon,authenticated',t);
 execute format('create trigger operator_change after insert or update or delete on public.%I for each row execute function private.operator_change()',t);
 end loop;
end $$;
alter table public.operator_audit enable row level security;
revoke all on public.operator_audit from anon,authenticated;
grant select on public.account_roles,public.role_invitations,public.operator_audit,public.moderation_reports,public.account_restrictions,public.post_moderation,public.moderation_appeals to authenticated;
grant select on public.app_release_policy,public.app_releases,public.app_appearance_items to anon,authenticated;
create policy roles_read on public.account_roles for select to authenticated using(user_id=(select auth.uid()) or (select private.role_rank())>=40);
create policy invitations_read on public.role_invitations for select to authenticated using((select private.role_rank())>=40);
create policy audit_read on public.operator_audit for select to authenticated using((select private.role_rank())>=30);
create policy releases_read on public.app_releases for select to anon,authenticated using(published);
create policy release_policy_read on public.app_release_policy for select to anon,authenticated using(true);
create policy appearance_read on public.app_appearance_items for select to anon,authenticated using(true);
create policy reports_read on public.moderation_reports for select to authenticated using(reporter=(select auth.uid()) or (select private.role_rank())>=20);
create policy restrictions_read on public.account_restrictions for select to authenticated using(user_id=(select auth.uid()) or (select private.role_rank())>=20);
create policy hidden_read on public.post_moderation for select to authenticated using(exists(select 1 from public.posts p where p.id=post_id and p.owner=(select auth.uid())) or (select private.role_rank())>=20);
create policy appeals_read on public.moderation_appeals for select to authenticated using(appellant=(select auth.uid()) or (select private.role_rank())>=20);

create function private.governance(command jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare actor uuid:=auth.uid(); op text:=command->>'op'; rank int; target uuid; identifier text; assigned text; invite public.role_invitations;
 item jsonb; report public.moderation_reports; appeal public.moderation_appeals; key uuid; post_key text; account_email text;
begin
 if actor is null then raise exception 'Authentication required' using errcode='42501'; end if;
 rank:=private.role_rank(actor);
 if op='access' then
  select lower(email) into account_email from auth.users where id=actor and email_confirmed_at is not null;
  select * into invite from public.role_invitations where email=account_email and claimed_at is null and expires_at>now() for update;
  if found and private.account_role(actor)='user' then
   insert into public.account_roles(user_id,role) values(actor,invite.role) on conflict(user_id) do update set role=excluded.role,updated_at=now();
   update public.role_invitations set claimed_by=actor,claimed_at=now() where email=account_email;
  end if;
  return jsonb_build_object('userID',actor,'role',private.account_role(actor),'restrictions',coalesce((select jsonb_agg(to_jsonb(r)) from public.account_restrictions r where r.user_id=actor and r.revoked_at is null and (r.expires_at is null or r.expires_at>now())),'[]'::jsonb));
 elsif op='set_role' then
  if rank<40 then raise exception 'Owner role required' using errcode='42501'; end if;
  perform pg_advisory_xact_lock(739021,1);
  identifier:=lower(btrim(command->>'identifier')); assigned:=command->>'role';
  if assigned not in ('owner','admin','moderator','user') or identifier is null then raise exception 'Invalid role assignment'; end if;
  select id into target from auth.users where id::text=identifier or (lower(email)=identifier and email_confirmed_at is not null);
  if target is null then
   if identifier not like '%@%.%' or length(identifier)>254 or assigned='user' then raise exception 'Account not found'; end if;
   insert into public.role_invitations(email,role) values(identifier,assigned) on conflict(email) do update set role=excluded.role,expires_at=now()+interval '7 days',claimed_at=null,claimed_by=null;
   return jsonb_build_object('pending',true);
  end if;
  if private.account_role(target)='owner' and assigned<>'owner' and (select count(*) from public.account_roles where role='owner')<=1 then raise exception 'Cannot remove the last owner'; end if;
  insert into public.account_roles(user_id,role,granted_by) values(target,assigned,actor) on conflict(user_id) do update set role=excluded.role,granted_by=actor,updated_at=now();
  update public.role_invitations set claimed_at=now(),claimed_by=target where email in (select lower(email) from auth.users where id=target) and claimed_at is null;
  return jsonb_build_object('userID',target,'role',assigned);
 elsif op='report' then
  perform pg_advisory_xact_lock(hashtextextended(actor::text,739022));
  if length(command->>'reason') not between 3 and 1000 then raise exception 'Invalid report reason'; end if;
  if command->>'targetType'='post' then
   if not private.can_read_post(command->>'targetID') then raise exception 'Post unavailable' using errcode='42501'; end if;
  elsif command->>'targetType'='account' then
   if not exists(select 1 from public.profiles where id::text=command->>'targetID') then raise exception 'Account unavailable'; end if;
  else raise exception 'Invalid report target'; end if;
  if (select count(*) from public.moderation_reports where reporter=actor and created_at>now()-interval '1 hour')>=20 then raise exception 'Report limit reached'; end if;
  select id into key from public.moderation_reports where reporter=actor and target_type=command->>'targetType' and target_id=command->>'targetID' and status in ('open','reviewing');
  if key is null then insert into public.moderation_reports(reporter,target_type,target_id,reason) values(actor,command->>'targetType',command->>'targetID',command->>'reason') returning id into key; end if;
  return jsonb_build_object('id',key);
 elsif op='appeal' then
  if command->>'restrictionID' is not null then
   if not exists(select 1 from public.account_restrictions where id=(command->>'restrictionID')::uuid and user_id=actor) then raise exception 'Restriction unavailable' using errcode='42501'; end if;
  elsif command->>'postID' is not null then
   if not exists(select 1 from public.posts where id=command->>'postID' and owner=actor) then raise exception 'Post unavailable' using errcode='42501'; end if;
  else raise exception 'Appeal target required'; end if;
  insert into public.moderation_appeals(appellant,restriction_id,post_id,reason) values(actor,(command->>'restrictionID')::uuid,command->>'postID',command->>'reason') returning id into key;
  return jsonb_build_object('id',key);
 elsif op='my_moderation' then
  return jsonb_build_object('reports',coalesce((select jsonb_agg(to_jsonb(r)) from public.moderation_reports r where reporter=actor),'[]'::jsonb),'restrictions',coalesce((select jsonb_agg(to_jsonb(r)) from public.account_restrictions r where user_id=actor),'[]'::jsonb),'posts',coalesce((select jsonb_agg(to_jsonb(m)) from public.post_moderation m join public.posts p on p.id=m.post_id where p.owner=actor),'[]'::jsonb),'appeals',coalesce((select jsonb_agg(to_jsonb(a)) from public.moderation_appeals a where appellant=actor),'[]'::jsonb));
 end if;
 if rank<20 then raise exception 'Staff role required' using errcode='42501'; end if;
 if op='queue' then
  return jsonb_build_object('reports',coalesce((select jsonb_agg(to_jsonb(r)) from (select * from public.moderation_reports where status in ('open','reviewing') order by created_at limit 100) r),'[]'::jsonb),'appeals',coalesce((select jsonb_agg(to_jsonb(a)) from (select * from public.moderation_appeals where status='pending' order by created_at limit 100) a),'[]'::jsonb));
 elsif op='restrict' then
  target:=(command->>'userID')::uuid;
  if private.role_rank(target)>=rank or target=actor then raise exception 'Cannot restrict this role' using errcode='42501'; end if;
  insert into public.account_restrictions(user_id,scope,reason,expires_at,issued_by) values(target,command->>'scope',command->>'reason',(command->>'expiresAt')::timestamptz,actor) returning id into key;
  return jsonb_build_object('id',key);
 elsif op in ('hide_post','restore_post') then
  post_key:=command->>'postID'; select owner into target from public.posts where id=post_key;
  if target is null or private.role_rank(target)>=rank then raise exception 'Cannot moderate this account' using errcode='42501'; end if;
  if op='hide_post' then
   insert into public.post_moderation(post_id,reason,expires_at,issued_by) values(post_key,command->>'reason',(command->>'expiresAt')::timestamptz,actor) on conflict(post_id) do update set reason=excluded.reason,expires_at=excluded.expires_at,revoked_at=null,issued_by=actor,created_at=now();
  else update public.post_moderation set revoked_at=now() where post_id=post_key; end if;
  return '{"ok":true}';
 elsif op='revoke_restriction' then
  select user_id into target from public.account_restrictions where id=(command->>'id')::uuid;
  if target is null or private.role_rank(target)>=rank then raise exception 'Cannot moderate this account' using errcode='42501'; end if;
  update public.account_restrictions set revoked_at=now() where id=(command->>'id')::uuid;
  return '{"ok":true}';
 elsif op='resolve_report' then
  update public.moderation_reports set status=command->>'status',updated_at=now() where id=(command->>'id')::uuid;
  return '{"ok":true}';
 elsif op='resolve_appeal' then
  select * into appeal from public.moderation_appeals where id=(command->>'id')::uuid for update;
  if not found or private.role_rank(appeal.appellant)>=rank or appeal.status<>'pending' then raise exception 'Appeal unavailable' using errcode='42501'; end if;
  if command->>'status'='accepted' then
   update public.account_restrictions set revoked_at=now() where id=appeal.restriction_id;
   update public.post_moderation set revoked_at=now() where post_id=appeal.post_id;
  end if;
  if command->>'status' not in ('accepted','rejected') then raise exception 'Invalid appeal decision'; end if;
  update public.moderation_appeals set status=command->>'status',response=command->>'response',reviewed_by=actor,updated_at=now() where id=appeal.id;
  return '{"ok":true}';
 end if;
 if rank<30 then raise exception 'Admin role required' using errcode='42501'; end if;
 if op='release_policy' then
  insert into public.app_release_policy(platform,latest_version,minimum_version,download_url,prompt_enabled) values(command->>'platform',command->>'latestVersion',coalesce(command->>'minimumVersion','0.0.0'),nullif(command->>'downloadURL',''),coalesce((command->>'promptEnabled')::boolean,false)) on conflict(platform) do update set latest_version=excluded.latest_version,minimum_version=excluded.minimum_version,download_url=excluded.download_url,prompt_enabled=excluded.prompt_enabled,updated_at=now();
 elsif op='release_notes' then
  insert into public.app_releases(platform,version,title,summary,sections,published) values(command->>'platform',command->>'version',command->>'title',command->'summary',command->'sections',coalesce((command->>'published')::boolean,false)) on conflict(platform,version) do update set title=excluded.title,summary=excluded.summary,sections=excluded.sections,published=excluded.published,updated_at=now();
 elsif op='appearance' then
  insert into public.app_appearance_items(platform,kind,key,enabled,starts_at,ends_at,configuration) values(command->>'platform',command->>'kind',command->>'key',coalesce((command->>'enabled')::boolean,true),(command->>'startsAt')::timestamptz,(command->>'endsAt')::timestamptz,coalesce(command->'configuration','{}')) on conflict(platform,kind,key) do update set enabled=excluded.enabled,starts_at=excluded.starts_at,ends_at=excluded.ends_at,configuration=excluded.configuration,updated_at=now();
 else raise exception 'Unknown governance operation'; end if;
 return '{"ok":true}';
end; $$;
revoke all on function private.governance(jsonb) from public,anon;
grant execute on function private.governance(jsonb) to authenticated;
create function public.account_governance(command jsonb) returns jsonb language sql security invoker set search_path='' as $$ select private.governance(command); $$;
revoke all on function public.account_governance(jsonb) from public,anon;
grant execute on function public.account_governance(jsonb) to authenticated;

-- Lazy expiration republishes restored content without requiring an optional cron extension.
-- It only touches decisions whose operator-provided expiry is already in the past.
create function private.runtime_configuration(client_platform text) returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if client_platform not in ('ios','android') then raise exception 'Invalid platform'; end if;
 update public.post_moderation set revoked_at=now() where revoked_at is null and expires_at<=now();
 return jsonb_build_object('platform',client_platform,'policy',(select to_jsonb(p) from public.app_release_policy p where platform=client_platform),
 'releases',coalesce((select jsonb_agg(to_jsonb(r) order by updated_at desc) from (select * from public.app_releases where platform=client_platform and published order by updated_at desc limit 30) r),'[]'::jsonb),
 'appearance',coalesce((select jsonb_agg(to_jsonb(a)) from public.app_appearance_items a where platform=client_platform and enabled and (starts_at is null or starts_at<=now()) and (ends_at is null or ends_at>now())),'[]'::jsonb));
end; $$;
revoke all on function private.runtime_configuration(text) from public;
grant execute on function private.runtime_configuration(text) to anon,authenticated;
create function public.runtime_configuration(client_platform text) returns jsonb language sql security invoker set search_path='' as $$ select private.runtime_configuration(client_platform); $$;
revoke all on function public.runtime_configuration(text) from public;
grant execute on function public.runtime_configuration(text) to anon,authenticated;
