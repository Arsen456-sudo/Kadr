-- Kadr: canonical rows, unique handles and authorization independent of the app.
create schema if not exists private;
revoke all on schema private from public;
grant usage on schema private to anon, authenticated;

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  handle text not null check (handle ~ '^[a-z0-9._]{3,30}$'),
  name text not null check (length(btrim(name)) between 1 and 80),
  bio text not null default '' check (length(bio) <= 2000),
  data jsonb not null default '{}' check (jsonb_typeof(data) = 'object' and octet_length(data::text) < 2000000),
  appearance jsonb not null default '{}',
  updated_at timestamptz not null default now(),
  constraint profiles_handle_unique unique (handle)
);
create table public.account_state (
  owner uuid primary key references public.profiles(id) on delete cascade,
  data jsonb not null default '{}' check (octet_length(data::text) < 4000000)
);
create table public.assets (
  name text primary key check (name ~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,199}$' and name not like '%..%'),
  owner uuid not null references auth.users(id) on delete cascade,
  bytes bigint not null check (bytes between 1 and 5000000000000),
  content_type text not null check (content_type ~ '^(video|image|audio)/'),
  ready boolean not null default false,
  upload_id text,
  parts jsonb not null default '[]',
  created_at timestamptz not null default now()
);
create index assets_owner_idx on public.assets(owner);
create table public.posts (
  id text primary key check (length(id) between 1 and 200),
  owner uuid not null references public.profiles(id) on delete cascade,
  data jsonb not null check (jsonb_typeof(data) = 'object' and octet_length(data::text) < 500000),
  private boolean not null default false,
  draft boolean not null default false,
  created_at timestamptz not null default now()
);
create index posts_feed_idx on public.posts(created_at desc, id) where not private and not draft;
create index posts_owner_idx on public.posts(owner, created_at desc);
create table public.follows (
  owner uuid not null references public.profiles(id) on delete cascade,
  followed uuid not null references public.profiles(id) on delete cascade,
  primary key(owner, followed), check (owner <> followed)
);
create index follows_followed_idx on public.follows(followed);
create table public.post_likes (
  owner uuid not null references public.profiles(id) on delete cascade,
  post_id text not null references public.posts(id) on delete cascade,
  primary key(owner, post_id)
);
create index post_likes_post_idx on public.post_likes(post_id);
create table public.post_saves (like public.post_likes including all);
alter table public.post_saves add foreign key(owner) references public.profiles(id) on delete cascade;
alter table public.post_saves add foreign key(post_id) references public.posts(id) on delete cascade;
create index post_saves_post_idx on public.post_saves(post_id);
create table public.comments (
  id uuid primary key,
  owner uuid not null references public.profiles(id) on delete cascade,
  post_id text not null references public.posts(id) on delete cascade,
  parent_id uuid,
  data jsonb not null check (length(btrim(data->>'text')) between 1 and 500),
  created_at timestamptz not null default now(),
  unique(id, post_id),
  foreign key(parent_id, post_id) references public.comments(id, post_id) on delete cascade
);
create index comments_post_idx on public.comments(post_id, created_at);
create index comments_owner_idx on public.comments(owner);
create index comments_parent_idx on public.comments(parent_id, post_id);
create table public.comment_likes (
  owner uuid not null references public.profiles(id) on delete cascade,
  comment_id uuid not null references public.comments(id) on delete cascade,
  primary key(owner, comment_id)
);
create index comment_likes_comment_idx on public.comment_likes(comment_id);
create table public.comment_pins (
  post_id text primary key references public.posts(id) on delete cascade,
  comment_id uuid not null,
  foreign key(comment_id, post_id) references public.comments(id, post_id) on delete cascade
);
create index comment_pins_comment_idx on public.comment_pins(comment_id, post_id);
create table public.messages (
  id uuid primary key,
  owner uuid not null references public.profiles(id) on delete cascade,
  recipient uuid not null references public.profiles(id) on delete cascade,
  data jsonb not null check (jsonb_typeof(data) = 'object' and octet_length(data::text) < 50000),
  created_at timestamptz not null default now(), check (owner <> recipient)
);
create index messages_pair_idx on public.messages(owner, recipient, created_at desc);
create index messages_recipient_idx on public.messages(recipient, created_at desc);
create table public.message_reactions (
  owner uuid not null references public.profiles(id) on delete cascade,
  message_id uuid not null references public.messages(id) on delete cascade,
  emoji text not null check (length(emoji) between 1 and 16), primary key(owner, message_id)
);
create index message_reactions_message_idx on public.message_reactions(message_id);

-- Internal helpers bypass RLS only to answer narrow authorization predicates.
-- They never return a private row or accept a caller-supplied acting identity.
create function private.blocked(peer uuid) returns boolean language sql stable security definer set search_path = '' as $$
  select (select auth.uid()) is not null and peer is not null and exists (
    select 1 from public.account_state a
    where (a.owner = (select auth.uid()) and coalesce(a.data->'preferences'->'blocked','[]') @> to_jsonb(array[peer::text]))
       or (a.owner = peer and coalesce(a.data->'preferences'->'blocked','[]') @> to_jsonb(array[(select auth.uid())::text]))
  );
$$;
create function private.can_read_post(post_key text) returns boolean language sql stable security definer set search_path = '' as $$
  select exists(select 1 from public.posts p where p.id = post_key
    and (p.owner = (select auth.uid()) or (not p.private and not p.draft and not private.blocked(p.owner))));
$$;
create function private.can_read_message(message_key uuid) returns boolean language sql stable security definer set search_path = '' as $$
  select (select auth.uid()) is not null and exists(select 1 from public.messages m
    where m.id = message_key and (select auth.uid()) in (m.owner, m.recipient));
$$;
create function private.can_message(peer uuid) returns boolean language sql stable security definer set search_path = '' as $$
  select (select auth.uid()) is not null and peer <> (select auth.uid()) and not private.blocked(peer)
    and case coalesce((select a.data->'preferences'->>'messagePermission' from public.account_state a where a.owner = peer), 'following')
      when 'everyone' then true
      when 'nobody' then false
      else exists(select 1 from public.follows f where f.owner = (select auth.uid()) and f.followed = peer) end;
$$;
create function private.can_read_asset(file_name text) returns boolean language sql stable security definer set search_path = '' as $$
  select exists(select 1 from public.assets a where a.name = file_name and (
    a.owner = (select auth.uid()) or (a.ready and (
      exists(select 1 from public.profiles p where not private.blocked(p.id) and file_name in (p.data->>'bannerFile',p.data->>'portraitFile',p.data->>'avatarVideoFile'))
      or exists(select 1 from public.posts p where private.can_read_post(p.id) and (
        p.data->>'file' = file_name or p.data->'extras'->>'coverFile' = file_name
        or exists(select 1 from jsonb_array_elements(coalesce(p.data->'media','[]')) item where item->>'file' = file_name)))
      or exists(select 1 from public.messages m where private.can_read_message(m.id) and m.data->>'attachmentFile' = file_name)
    ))));
$$;

alter table public.profiles enable row level security;
create policy profiles_read on public.profiles for select to anon, authenticated using (not private.blocked(id));
create policy profiles_insert on public.profiles for insert to authenticated with check (id = (select auth.uid()));
create policy profiles_update on public.profiles for update to authenticated using (id = (select auth.uid())) with check (id = (select auth.uid()));
alter table public.account_state enable row level security;
create policy account_owner on public.account_state for all to authenticated using (owner = (select auth.uid())) with check (owner = (select auth.uid()));
alter table public.assets enable row level security;
create policy assets_read on public.assets for select to anon, authenticated using (private.can_read_asset(name));
-- Upload metadata is controlled by the narrow RPC below, not direct client writes.
alter table public.posts enable row level security;
create policy posts_read on public.posts for select to anon, authenticated using (private.can_read_post(id));
create policy posts_owner on public.posts for all to authenticated using (owner = (select auth.uid())) with check (owner = (select auth.uid()));
alter table public.follows enable row level security;
create policy follows_read on public.follows for select to anon, authenticated using (not private.blocked(owner) and not private.blocked(followed));
create policy follows_owner on public.follows for all to authenticated using (owner = (select auth.uid())) with check (owner = (select auth.uid()) and not private.blocked(followed));
alter table public.post_likes enable row level security;
create policy likes_read on public.post_likes for select to anon, authenticated using (private.can_read_post(post_id) and not private.blocked(owner));
create policy likes_owner on public.post_likes for all to authenticated using (owner = (select auth.uid())) with check (owner = (select auth.uid()) and private.can_read_post(post_id));
alter table public.post_saves enable row level security;
create policy saves_owner on public.post_saves for all to authenticated using (owner = (select auth.uid())) with check (owner = (select auth.uid()) and private.can_read_post(post_id));
alter table public.comments enable row level security;
create policy comments_read on public.comments for select to anon, authenticated using (private.can_read_post(post_id) and not private.blocked(owner));
create policy comments_owner on public.comments for all to authenticated using (owner = (select auth.uid())) with check (owner = (select auth.uid()) and private.can_read_post(post_id));
alter table public.comment_likes enable row level security;
create policy comment_likes_read on public.comment_likes for select to anon, authenticated using (exists(select 1 from public.comments c where c.id = comment_id));
create policy comment_likes_owner on public.comment_likes for all to authenticated using (owner = (select auth.uid())) with check (owner = (select auth.uid()) and exists(select 1 from public.comments c where c.id = comment_id));
alter table public.comment_pins enable row level security;
create policy comment_pins_read on public.comment_pins for select to anon, authenticated using (private.can_read_post(post_id));
create policy comment_pins_owner on public.comment_pins for all to authenticated using (exists(select 1 from public.posts p where p.id = post_id and p.owner = (select auth.uid()))) with check (exists(select 1 from public.posts p where p.id = post_id and p.owner = (select auth.uid())));
alter table public.messages enable row level security;
create policy messages_read on public.messages for select to authenticated using ((select auth.uid()) in (owner,recipient));
create policy messages_insert on public.messages for insert to authenticated with check (owner = (select auth.uid()) and private.can_message(recipient));
create policy messages_update on public.messages for update to authenticated using (owner = (select auth.uid())) with check (owner = (select auth.uid()) and private.can_message(recipient));
create policy messages_delete on public.messages for delete to authenticated using (owner = (select auth.uid()));
alter table public.message_reactions enable row level security;
create policy message_reactions_read on public.message_reactions for select to authenticated using (private.can_read_message(message_id));
create policy message_reactions_owner on public.message_reactions for all to authenticated using (owner = (select auth.uid())) with check (owner = (select auth.uid()) and private.can_read_message(message_id));

-- All write payloads pass the same validations even when REST bypasses the Worker.
create function private.validate_payload() returns trigger language plpgsql set search_path = '' as $$
declare item jsonb; file_name text; files text[] := '{}';
begin
  if tg_table_name = 'profiles' then
    new.handle := lower(btrim(new.handle));
    new.data := jsonb_strip_nulls(jsonb_build_object('id',new.id,'handle',new.handle,'name',new.name,'bio',new.bio,
      'avatar',new.data->'avatar','bannerFile',new.data->'bannerFile','portraitFile',new.data->'portraitFile',
      'avatarVideoFile',new.data->'avatarVideoFile','avatarRevision',new.data->'avatarRevision'));
    files := array[new.data->>'bannerFile',new.data->>'portraitFile',new.data->>'avatarVideoFile'];
    new.updated_at := now();
  elsif tg_table_name = 'posts' then
    new.private := coalesce((new.data->'options'->>'onlyMe')::boolean,false);
    new.draft := coalesce((new.data->>'isDraft')::boolean,false);
    new.data := new.data || jsonb_build_object('id',new.id,'authorID',new.owner);
    if length(coalesce(new.data->>'caption','')) > 10000 then raise exception 'Caption too long'; end if;
    files := array[new.data->>'file',new.data->'extras'->>'coverFile'];
    for item in select jsonb_array_elements(coalesce(new.data->'media','[]')) loop
      if item->>'remoteURL' is not null then raise exception 'Remote media URLs are server controlled'; end if;
      files := array_append(files,item->>'file');
    end loop;
  elsif tg_table_name = 'comments' then
    if not exists(select 1 from public.posts p where p.id = new.post_id and coalesce((p.data->'options'->>'allowsComments')::boolean,true)) then raise exception 'Comments disabled'; end if;
    new.data := (new.data - 'likes' - 'pinned') || jsonb_build_object('id',new.id,'authorID',new.owner,'parentID',new.parent_id);
  elsif tg_table_name = 'messages' then
    if tg_op = 'UPDATE' and (new.owner <> old.owner or new.recipient <> old.recipient or new.id <> old.id) then raise exception 'Message identity is immutable'; end if;
    if length(coalesce(new.data->>'text','')) > 4000 or (length(btrim(coalesce(new.data->>'text',''))) = 0 and new.data->>'attachmentFile' is null and new.data->>'postID' is null) then raise exception 'Invalid message'; end if;
    if new.data->>'postID' is not null and not private.can_read_post(new.data->>'postID') then raise exception 'Post not visible'; end if;
    if new.data->>'replyTo' is not null and not exists(select 1 from public.messages m where m.id = (new.data->>'replyTo')::uuid and ((m.owner=new.owner and m.recipient=new.recipient) or (m.owner=new.recipient and m.recipient=new.owner))) then raise exception 'Reply is outside this conversation'; end if;
    new.data := (new.data - 'reactions') || jsonb_build_object('id',new.id,'senderID',new.owner,'recipientID',new.recipient);
    files := array[new.data->>'attachmentFile'];
  end if;
  foreach file_name in array files loop
    if file_name is not null and not exists(select 1 from public.assets a where a.name=file_name and a.owner=(select auth.uid()) and a.ready) then raise exception 'Media must be uploaded by its owner first'; end if;
  end loop;
  return new;
end;
$$;
create trigger profiles_validate before insert or update on public.profiles for each row execute function private.validate_payload();
create trigger posts_validate before insert or update on public.posts for each row execute function private.validate_payload();
create trigger comments_validate before insert or update on public.comments for each row execute function private.validate_payload();
create trigger messages_validate before insert or update on public.messages for each row execute function private.validate_payload();

revoke all on all tables in schema public from anon, authenticated;
grant select on public.profiles,public.posts,public.follows,public.post_likes,public.comments,public.comment_likes,public.comment_pins,public.assets to anon,authenticated;
grant select on public.account_state,public.post_saves,public.messages,public.message_reactions to authenticated;
grant insert,update on public.profiles to authenticated;
grant insert,update,delete on public.account_state,public.posts,public.follows,public.post_likes,public.post_saves,public.comments,public.comment_likes,public.comment_pins,public.messages,public.message_reactions to authenticated;
revoke all on all functions in schema private from public;
grant execute on function private.blocked(uuid),private.can_read_post(text),private.can_read_message(uuid),private.can_message(uuid),private.can_read_asset(text) to anon,authenticated;

-- Realtime uses the same row policies; publishing never grants row visibility.
alter publication supabase_realtime add table public.messages,public.message_reactions,public.post_likes,public.comments,public.follows;
