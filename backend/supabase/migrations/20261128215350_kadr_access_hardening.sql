-- Supabase's default function grants include anon explicitly, not just PUBLIC.
revoke execute on function public.apply_sync_batch(jsonb),public.register_asset(text,bigint,text),public.asset_progress(text,text,boolean,jsonb) from anon;
revoke all on all functions in schema private from anon,authenticated;
grant execute on function private.blocked(uuid),private.can_read_post(text),private.can_read_message(uuid),private.can_message(uuid),private.can_read_asset(text) to anon,authenticated;
grant execute on function private.register_asset(text,bigint,text),private.asset_progress(text,text,boolean,jsonb) to authenticated;

-- Anonymous/public viewers may see media metadata, never multipart upload state.
revoke select on public.assets from anon,authenticated;
grant select(name,owner,bytes,content_type,ready,created_at) on public.assets to anon,authenticated;
create function private.asset_upload_status(file_name text) returns public.assets language plpgsql stable security definer set search_path='' as $$
declare actor uuid := (select auth.uid()); item public.assets;
begin
  if actor is null then raise exception 'Account required' using errcode='42501'; end if;
  select * into item from public.assets where name=file_name and owner=actor;
  if item.name is null then raise exception 'Upload not found' using errcode='42501'; end if;
  return item;
end;
$$;
create function public.asset_upload_status(file_name text) returns public.assets language sql stable security invoker set search_path='' as $$ select private.asset_upload_status(file_name); $$;
revoke all on function private.asset_upload_status(text),public.asset_upload_status(text) from public,anon;
grant execute on function private.asset_upload_status(text),public.asset_upload_status(text) to authenticated;

create function private.post_exists(post_key text) returns boolean language sql stable security definer set search_path='' as $$ select exists(select 1 from public.posts p where p.id=post_key); $$;
revoke all on function private.post_exists(text) from public;
grant execute on function private.post_exists(text) to anon,authenticated;
alter policy sync_read on public.sync_records using (
  owner=(select auth.uid()) or (audience='participants' and (select auth.uid())=any(participants))
  or (audience='public' and not private.blocked(owner) and (post_id is null or private.can_read_post(post_id) or (payload->>'deleted'='true' and not private.post_exists(post_id))))
);

create or replace function private.publish_change() returns trigger language plpgsql security definer set search_path='' as $$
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
    if post_key is null then select s.post_id into post_key from public.sync_records s where s.owner=actor and s.resource=kind and s.entity_id=entity; end if;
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
  if post_key is not null and kind not in ('post','privatePost','draft') and access='public' then
    if exists(select 1 from public.posts p where p.id=post_key and (p.private or p.draft)) then access:='owner';
    elsif not private.post_exists(post_key) then
      select s.audience into access from public.sync_records s where s.owner=actor and s.resource=kind and s.entity_id=entity;
      access:=coalesce(access,'owner');
    end if;
  end if;
  perform private.emit_sync(actor,kind,entity,body,access,post_key,peers);
  return null;
end;
$$;
