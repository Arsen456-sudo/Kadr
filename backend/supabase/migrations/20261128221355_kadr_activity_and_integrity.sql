create table public.activities (
  id uuid primary key default gen_random_uuid(),
  owner uuid not null references public.profiles(id) on delete cascade,
  actor uuid not null references public.profiles(id) on delete cascade,
  kind text not null check(kind in ('follow','like','comment')),
  post_id text,
  created_at timestamptz not null default now()
);
create index activities_owner_idx on public.activities(owner,created_at desc);
create index activities_actor_idx on public.activities(actor);
alter table public.activities enable row level security;
create policy activities_read on public.activities for select to authenticated using(owner=(select auth.uid()));
revoke all on public.activities from anon,authenticated;
grant select on public.activities to authenticated;
create function private.create_activity() returns trigger language plpgsql security definer set search_path='' as $$
declare recipient uuid; kind text; post_key text;
begin
  if tg_table_name='follows' then recipient:=new.followed; kind:='follow';
  elsif tg_table_name='post_likes' then select p.owner into recipient from public.posts p where p.id=new.post_id; kind:='like'; post_key:=new.post_id;
  elsif tg_table_name='comments' then select p.owner into recipient from public.posts p where p.id=new.post_id; kind:='comment'; post_key:=new.post_id;
  end if;
  if recipient is not null and recipient<>new.owner then insert into public.activities(owner,actor,kind,post_id) values(recipient,new.owner,kind,post_key); end if;
  return null;
end;
$$;
create trigger create_activity after insert on public.follows for each row execute function private.create_activity();
create trigger create_activity after insert on public.post_likes for each row execute function private.create_activity();
create trigger create_activity after insert on public.comments for each row execute function private.create_activity();
create function private.publish_activity() returns trigger language plpgsql security definer set search_path='' as $$
declare body jsonb;
begin
  if tg_op='DELETE' then perform private.emit_sync(old.owner,'activity',old.id::text,'{"deleted":true}','owner');
  else
    body:=jsonb_strip_nulls(jsonb_build_object('id',new.id,'recipientID',new.owner,'actorID',new.actor,'kind',new.kind,'postID',new.post_id,'createdAt',extract(epoch from new.created_at)-978307200));
    perform private.emit_sync(new.owner,'activity',new.id::text,body,'owner');
  end if;
  return null;
end;
$$;
create trigger publish_activity after insert or delete on public.activities for each row execute function private.publish_activity();
revoke all on function private.create_activity(),private.publish_activity() from public,anon,authenticated;
alter publication supabase_realtime add table public.activities,public.profiles,public.posts;

alter table public.posts add constraint posts_required_fields check(data ?& array['id','authorID','caption','file','credit'] and jsonb_typeof(data->'file')='string' and length(data->>'file')>0);
alter table public.comments add constraint comments_required_text check(data ? 'text' and jsonb_typeof(data->'text')='string');
alter table public.messages add constraint messages_required_text check(data ? 'text' and jsonb_typeof(data->'text')='string');
revoke update on public.follows,public.post_likes,public.post_saves,public.comment_likes from authenticated;
create function private.fix_identity_and_time() returns trigger language plpgsql set search_path='' as $$
begin
  if tg_op='UPDATE' then
    if new.id<>old.id or new.owner<>old.owner then raise exception 'Resource identity is immutable'; end if;
    new.created_at:=old.created_at;
    if tg_table_name='comments' and (new.post_id<>old.post_id or new.parent_id is distinct from old.parent_id) then raise exception 'Comment parent is immutable'; end if;
  end if;
  if tg_table_name in ('comments','messages') then new.data:=new.data||jsonb_build_object('createdAt',extract(epoch from new.created_at)-978307200); end if;
  if tg_table_name='messages' then new.data:=new.data-'attachmentRemoteURL'; end if;
  return new;
end;
$$;
create trigger z_fix_identity before insert or update on public.posts for each row execute function private.fix_identity_and_time();
create trigger z_fix_identity before insert or update on public.comments for each row execute function private.fix_identity_and_time();
create trigger z_fix_identity before insert or update on public.messages for each row execute function private.fix_identity_and_time();
revoke all on function private.fix_identity_and_time() from public,anon,authenticated;
