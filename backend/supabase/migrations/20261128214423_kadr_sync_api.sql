-- A serialized revision clock avoids missing transactions that commit out of order.
create table private.sync_clock (id boolean primary key default true check(id), version bigint not null);
insert into private.sync_clock values (true,0);
create table public.sync_records (
  owner uuid not null, resource text not null, entity_id text not null,
  payload jsonb not null, audience text not null check(audience in ('public','owner','participants')),
  post_id text, participants uuid[] not null default '{}', version bigint not null,
  primary key(owner,resource,entity_id)
);
create index sync_records_version_idx on public.sync_records(version);
create index sync_records_post_idx on public.sync_records(post_id);
alter table public.sync_records enable row level security;
create policy sync_read on public.sync_records for select to anon,authenticated using (
  owner = (select auth.uid())
  or (audience='participants' and (select auth.uid()) = any(participants))
  or (audience='public' and not private.blocked(owner) and (post_id is null or private.can_read_post(post_id)
      or (payload->>'deleted' = 'true' and not exists(select 1 from public.posts p where p.id=post_id))))
);
revoke all on public.sync_records from anon,authenticated;
grant select on public.sync_records to anon,authenticated;

create function private.emit_sync(actor uuid, kind text, entity text, body jsonb, access text default 'public', post_key text default null, peers uuid[] default '{}')
returns void language plpgsql security definer set search_path='' as $$
declare revision bigint;
begin
  if pg_trigger_depth() = 0 then raise exception 'Internal trigger only'; end if;
  if exists(select 1 from public.sync_records s where s.owner=actor and s.resource=kind and s.entity_id=entity and s.payload=body and s.audience=access and s.participants=peers) then return; end if;
  update private.sync_clock set version=version+1 where id returning version into revision;
  insert into public.sync_records(owner,resource,entity_id,payload,audience,post_id,participants,version)
    values(actor,kind,entity,body,access,post_key,peers,revision)
    on conflict(owner,resource,entity_id) do update set payload=excluded.payload,audience=excluded.audience,post_id=excluded.post_id,participants=excluded.participants,version=excluded.version;
end;
$$;
create function private.publish_change() returns trigger language plpgsql security definer set search_path='' as $$
declare row_data jsonb; body jsonb; actor uuid; post_key text; kind text; entity text; access text := 'public'; peers uuid[] := '{}'; parent public.messages; author uuid;
begin
  row_data := case when tg_op='DELETE' then to_jsonb(old) else to_jsonb(new) end;
  actor := (row_data->>'owner')::uuid;
  body := case when tg_op='DELETE' then '{"deleted":true}'::jsonb else row_data->'data' end;
  case tg_table_name
  when 'profiles' then
    actor := (row_data->>'id')::uuid; entity := actor::text; kind := 'profile';
    perform private.emit_sync(actor,'appearance',entity,case when tg_op='DELETE' then '{}'::jsonb else row_data->'appearance' end);
  when 'posts' then
    entity := row_data->>'id'; post_key := entity;
    kind := case when (row_data->>'draft')::boolean then 'draft' when (row_data->>'private')::boolean then 'privatePost' else 'post' end;
    access := case when (row_data->>'private')::boolean or (row_data->>'draft')::boolean then 'owner' else 'public' end;
    if tg_op='UPDATE' and (old.draft <> new.draft or old.private <> new.private) then
      perform private.emit_sync(actor,case when old.draft then 'draft' when old.private then 'privatePost' else 'post' end,entity,'{"deleted":true}',case when old.draft or old.private then 'owner' else 'public' end,post_key);
    end if;
  when 'account_state' then kind := 'preferences'; entity := actor::text; access := 'owner';
  when 'follows' then
    kind := 'following'; entity := actor::text;
    select jsonb_build_object('ids',coalesce(jsonb_agg(f.followed order by f.followed),'[]')) into body from public.follows f where f.owner=actor;
  when 'post_likes' then
    kind := 'reaction'; entity := row_data->>'post_id'; post_key := entity;
    body := jsonb_build_object('postID',entity,'liked',tg_op<>'DELETE','bookmarked',false);
  when 'post_saves' then
    kind := 'bookmark'; entity := row_data->>'post_id'; post_key := entity; access := 'owner';
    body := jsonb_build_object('postID',entity,'bookmarked',tg_op<>'DELETE');
  when 'comments' then
    kind := 'comment'; entity := row_data->>'id'; post_key := row_data->>'post_id';
    body := jsonb_build_object('postID',post_key,'comment',body);
    if tg_op='DELETE' then body := body || '{"deleted":true}'; end if;
  when 'comment_likes' then
    kind := 'commentReaction'; entity := row_data->>'comment_id';
    select c.post_id into post_key from public.comments c where c.id=entity::uuid;
    body := jsonb_build_object('postID',post_key,'commentID',entity,'liked',tg_op<>'DELETE');
  when 'comment_pins' then
    kind := 'commentPin'; entity := row_data->>'post_id'; post_key := entity;
    select p.owner into actor from public.posts p where p.id=post_key;
    if actor is null then return null; end if;
    body := jsonb_build_object('postID',post_key,'commentID',case when tg_op='DELETE' then null else row_data->>'comment_id' end);
  when 'messages' then
    kind := 'message'; entity := row_data->>'id'; access := 'participants'; peers := array[actor,(row_data->>'recipient')::uuid];
  when 'message_reactions' then
    kind := 'messageReaction'; entity := row_data->>'message_id'; access := 'participants';
    select * into parent from public.messages m where m.id=entity::uuid;
    peers := array[parent.owner,parent.recipient];
    body := jsonb_build_object('messageID',entity,'emoji',case when tg_op='DELETE' then '' else row_data->>'emoji' end);
  else return null;
  end case;
  perform private.emit_sync(actor,kind,entity,body,access,post_key,peers);
  return null;
end;
$$;
do $$ declare table_name text; begin
  foreach table_name in array array['profiles','account_state','posts','follows','post_likes','post_saves','comments','comment_likes','comment_pins','messages','message_reactions'] loop
    execute format('create trigger publish_change after insert or update or delete on public.%I for each row execute function private.publish_change()',table_name);
  end loop;
end $$;
revoke all on all functions in schema private from public;

create function public.pull_sync(after_version bigint default 0, page_size integer default 200)
returns jsonb language sql stable security invoker set search_path='' as $$
  with page as (select * from public.sync_records where version>greatest(0,after_version) order by version limit least(200,greatest(1,page_size)))
  select jsonb_build_object('records',coalesce(jsonb_agg(jsonb_build_object('owner',owner,'resource',resource,'entityID',entity_id,'payload',payload) order by version),'[]'),
    'cursor',coalesce(max(version),after_version)) from page;
$$;

-- Asset ownership is allocated before uploading. The Worker verifies R2 bytes
-- independently before serving or completing a request; no R2 credentials reach iOS.
create function public.register_asset(file_name text, file_bytes bigint, mime text) returns public.assets
language plpgsql security definer set search_path='' as $$
declare actor uuid := (select auth.uid()); item public.assets;
begin
  if actor is null then raise exception 'Account required' using errcode='42501'; end if;
  insert into public.assets(name,owner,bytes,content_type) values(file_name,actor,file_bytes,mime) on conflict(name) do nothing;
  select * into item from public.assets where name=file_name and owner=actor;
  if item.name is null or item.bytes<>file_bytes or item.content_type<>mime then raise exception 'Asset identity conflict' using errcode='23505'; end if;
  return item;
end;
$$;
-- These owner-only RPCs do not authorize file reads: ready bytes are also checked
-- in R2 and every read still passes assets RLS.
create function public.asset_progress(file_name text, upload text, complete boolean default false, part jsonb default null) returns public.assets
language plpgsql security definer set search_path='' as $$
declare actor uuid := (select auth.uid()); item public.assets;
begin
  if actor is null then raise exception 'Account required' using errcode='42501'; end if;
  select * into item from public.assets where name=file_name and owner=actor for update;
  if item.name is null then raise exception 'Asset not found' using errcode='42501'; end if;
  if item.ready then return item; end if;
  if item.upload_id is not null and item.upload_id<>upload then raise exception 'Upload mismatch'; end if;
  update public.assets set upload_id=upload,ready=complete,
    parts=case when part is null then parts else (select coalesce(jsonb_agg(p),'[]') from jsonb_array_elements(parts) p where p->>'partNumber'<>part->>'partNumber') || jsonb_build_array(part) end
    where name=file_name returning * into item;
  return item;
end;
$$;
-- Only the two small owner-authorized asset RPCs are SECURITY DEFINER entry points.
-- Keep them in the private schema and expose invoker wrappers instead.
alter function public.register_asset(text,bigint,text) set schema private;
alter function public.asset_progress(text,text,boolean,jsonb) set schema private;
create function public.register_asset(file_name text,file_bytes bigint,mime text) returns public.assets language sql security invoker set search_path='' as $$ select private.register_asset(file_name,file_bytes,mime); $$;
create function public.asset_progress(file_name text,upload text,complete boolean default false,part jsonb default null) returns public.assets language sql security invoker set search_path='' as $$ select private.asset_progress(file_name,upload,complete,part); $$;
revoke all on function private.register_asset(text,bigint,text),private.asset_progress(text,text,boolean,jsonb) from public;
grant execute on function private.register_asset(text,bigint,text),private.asset_progress(text,text,boolean,jsonb) to authenticated;

create function public.apply_sync_batch(items jsonb) returns jsonb language plpgsql security invoker set search_path='' as $$
declare actor uuid := (select auth.uid()); item jsonb; value jsonb; kind text; entity text; target uuid; post_key text; comment_key uuid; ids uuid[]; file_name text;
begin
  if actor is null then raise exception 'Account required' using errcode='42501'; end if;
  if jsonb_typeof(items)<>'array' or jsonb_array_length(items)>50 then raise exception 'Batch limit is 50'; end if;
  for item in select jsonb_array_elements(items) loop
    if (item->>'owner')::uuid<>actor then raise exception 'Owner mismatch' using errcode='42501'; end if;
    kind:=item->>'resource'; entity:=item->>'entityID'; value:=item->'payload';
    if value is null or jsonb_typeof(value)<>'object' then raise exception 'Invalid resource payload'; end if;
    if value->>'deleted'='true' then
      case kind
      when 'post' then delete from public.posts where id=entity and owner=actor and not draft;
      when 'draft' then delete from public.posts where id=entity and owner=actor and draft;
      when 'comment' then delete from public.comments where id=entity::uuid and owner=actor;
      when 'message' then delete from public.messages where id=entity::uuid and owner=actor;
      else raise exception 'Unsupported deletion'; end case;
      continue;
    end if;
    case kind
    when 'profile' then
      if entity::uuid<>actor or (value->>'id')::uuid<>actor then raise exception 'Profile identity mismatch'; end if;
      insert into public.profiles(id,handle,name,bio,data) values(actor,lower(value->>'handle'),value->>'name',coalesce(value->>'bio',''),value)
        on conflict(id) do update set handle=excluded.handle,name=excluded.name,bio=excluded.bio,data=excluded.data;
    when 'appearance' then
      update public.profiles set appearance=jsonb_strip_nulls(jsonb_build_object('theme',value->'theme','accent',value->'accent','accentMode',value->'accentMode','introduction',value->'introduction','links',value->'links','pinnedPosts',value->'pinnedPosts','bannerStart',value->'bannerStart','interests',value->'interests')) where id=actor;
    when 'preferences' then
      insert into public.account_state(owner,data) values(actor,value) on conflict(owner) do update set data=excluded.data;
    when 'post','draft' then
      if value->>'id'<>entity or (value->>'authorID')::uuid<>actor then raise exception 'Post identity mismatch'; end if;
      insert into public.posts(id,owner,data) values(entity,actor,value||jsonb_build_object('isDraft',kind='draft'))
        on conflict(id) do update set data=excluded.data where public.posts.owner=actor;
      if not found then raise exception 'Post identity conflict' using errcode='23505'; end if;
    when 'following' then
      select coalesce(array_agg(s::uuid),'{}') into ids from jsonb_array_elements_text(value->'ids') s;
      delete from public.follows where owner=actor and not (followed=any(ids));
      insert into public.follows(owner,followed) select actor,unnest(ids) on conflict do nothing;
    when 'reaction' then
      post_key:=value->>'postID';
      if coalesce((value->>'liked')::boolean,false) then insert into public.post_likes values(actor,post_key) on conflict do nothing;
      else delete from public.post_likes where owner=actor and post_id=post_key; end if;
      if coalesce((value->>'bookmarked')::boolean,false) then insert into public.post_saves values(actor,post_key) on conflict do nothing;
      else delete from public.post_saves where owner=actor and post_id=post_key; end if;
    when 'comment' then
      if (value->'comment'->>'authorID')::uuid<>actor or (value->'comment'->>'id')::uuid<>entity::uuid then raise exception 'Comment identity mismatch'; end if;
      insert into public.comments(id,owner,post_id,parent_id,data) values(entity::uuid,actor,value->>'postID',(value->'comment'->>'parentID')::uuid,value->'comment')
        on conflict(id) do update set data=excluded.data where public.comments.owner=actor and public.comments.post_id=excluded.post_id;
      if not found then raise exception 'Comment identity conflict'; end if;
    when 'commentReaction' then
      comment_key:=(value->>'commentID')::uuid;
      if coalesce((value->>'liked')::boolean,false) then insert into public.comment_likes values(actor,comment_key) on conflict do nothing;
      else delete from public.comment_likes where owner=actor and comment_id=comment_key; end if;
    when 'commentPin' then
      post_key:=value->>'postID';
      if value->>'commentID' is null then delete from public.comment_pins where post_id=post_key;
      else insert into public.comment_pins values(post_key,(value->>'commentID')::uuid) on conflict(post_id) do update set comment_id=excluded.comment_id; end if;
    when 'message' then
      if (value->>'senderID')::uuid<>actor or (value->>'id')::uuid<>entity::uuid then raise exception 'Message identity mismatch'; end if;
      insert into public.messages(id,owner,recipient,data) values(entity::uuid,actor,(value->>'recipientID')::uuid,value)
        on conflict(id) do update set data=excluded.data where public.messages.owner=actor and public.messages.recipient=excluded.recipient;
      if not found then raise exception 'Message identity conflict'; end if;
    when 'messageReaction' then
      if coalesce(value->>'emoji','')='' then delete from public.message_reactions where owner=actor and message_id=(value->>'messageID')::uuid;
      else insert into public.message_reactions values(actor,(value->>'messageID')::uuid,value->>'emoji') on conflict(owner,message_id) do update set emoji=excluded.emoji; end if;
    else raise exception 'Unknown resource type';
    end case;
  end loop;
  return jsonb_build_object('accepted',jsonb_array_length(items));
end;
$$;
revoke all on function public.pull_sync(bigint,integer),public.apply_sync_batch(jsonb),public.register_asset(text,bigint,text),public.asset_progress(text,text,boolean,jsonb) from public;
grant execute on function public.pull_sync(bigint,integer) to anon,authenticated;
grant execute on function public.apply_sync_batch(jsonb),public.register_asset(text,bigint,text),public.asset_progress(text,text,boolean,jsonb) to authenticated;
