-- Personal Saved Messages use the existing participant-only table and realtime stream.
-- Self messages are visible to their owner; permissions for other peers stay unchanged.
alter table public.messages drop constraint if exists messages_check;
create or replace function private.can_message(peer uuid) returns boolean
language sql stable security definer set search_path='' as $$
  select (select auth.uid()) is not null and (
    peer = (select auth.uid()) or (
      not private.blocked(peer)
      and case coalesce((select a.data->'preferences'->>'messagePermission' from public.account_state a where a.owner=peer), 'following')
        when 'everyone' then true when 'nobody' then false
        else exists(select 1 from public.follows f where f.owner=(select auth.uid()) and f.followed=peer) end
    )
  );
$$;
-- Unknown document formats are served only as inert, downloadable binary files.
alter table public.assets drop constraint if exists assets_content_type_check;
alter table public.assets add constraint assets_content_type_check
  check (content_type ~ '^(video|image|audio)/' or content_type='application/octet-stream');
