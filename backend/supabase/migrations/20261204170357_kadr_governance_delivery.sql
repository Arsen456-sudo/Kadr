-- Recheck owner authority after serializing concurrent role changes.
create or replace function private.governance(command jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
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
  if private.role_rank(actor)<40 then raise exception 'Owner role required' using errcode='42501'; end if;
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

do $$ begin
 if not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='sync_records') then
  alter publication supabase_realtime add table public.sync_records;
 end if;
end $$;
insert into public.app_releases(platform,version,title,summary,sections,published) values('ios','0.7.12','A steadier chat','["Chat history keeps its position when new messages arrive.", "Bubble spacing and keyboard scrolling are improved."]'::jsonb,'[{"title": "Scrolling and keyboard", "detail": "Identical updates no longer restart scrolling. Reading older messages preserves the visible position. The latest messages remain above the composer as the keyboard moves. Sending keeps the keyboard open."}, {"title": "Message bubble layout", "detail": "Short bubbles fit their contents. Timestamps stay at the bottom with space reserved on the last line. Consistent edge insets and cached measured row heights reduce layout corrections."}]'::jsonb,true) on conflict(platform,version) do nothing;
insert into public.app_releases(platform,version,title,summary,sections,published) values('android','0.1.13','Reliable messaging and diagnostics','["Messages use atomic server acknowledgements and safer retries.", "Connection recovery and coded error reports are improved."]'::jsonb,'[{"title": "Chat synchronization", "detail": "Incoming events refresh chats directly. Cached history appears immediately. Pending edits are preserved and confirmed deletions are reconciled."}, {"title": "Safer delivery", "detail": "One atomic database operation sends each message. Retrying its ID returns the original acknowledgement without duplicates. Only transient failures have bounded retries."}, {"title": "Connection and error reports", "detail": "Reconnection, heartbeat monitoring and synchronization backoff improve recovery. Copyable diagnostic reports contain stable codes without message contents or tokens."}]'::jsonb,true) on conflict(platform,version) do nothing;
