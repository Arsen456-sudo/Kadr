create function private.comment_allowed(post_key text, body text) returns boolean language sql stable security definer set search_path='' as $$
  select (select auth.uid()) is not null and private.can_read_post(post_key) and not exists (
    select 1 from public.posts p join public.account_state a on a.owner=p.owner,
      lateral jsonb_array_elements_text(coalesce(a.data->'preferences'->'mutedWords','[]')) word
    where p.id=post_key and length(btrim(word))>0 and strpos(lower(body),lower(word))>0
  );
$$;
revoke all on function private.comment_allowed(text,text) from public,anon;
grant execute on function private.comment_allowed(text,text) to authenticated;
create or replace function private.fix_identity_and_time() returns trigger language plpgsql set search_path='' as $$
begin
  if tg_op='UPDATE' then
    if new.id<>old.id or new.owner<>old.owner then raise exception 'Resource identity is immutable'; end if;
    new.created_at:=old.created_at;
    if tg_table_name='comments' then
      if new.post_id<>old.post_id or new.parent_id is distinct from old.parent_id then raise exception 'Comment parent is immutable'; end if;
    end if;
  end if;
  if tg_table_name in ('comments','messages') then new.data:=new.data||jsonb_build_object('createdAt',extract(epoch from new.created_at)-978307200); end if;
  if tg_table_name='messages' then new.data:=new.data-'attachmentRemoteURL'; end if;
  if tg_table_name='comments' then
    if not private.comment_allowed(new.post_id,new.data->>'text') then raise exception 'Comment is not allowed by author preferences'; end if;
  end if;
  return new;
end;
$$;
alter table public.posts add constraint posts_text_types check(jsonb_typeof(data->'caption')='string' and jsonb_typeof(data->'credit')='string');
