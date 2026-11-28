-- A formerly public post must send a content-free revocation even after it
-- becomes private. The owner's privatePost record remains owner-only.
alter policy sync_read on public.sync_records using (
  owner=(select auth.uid()) or (audience='participants' and (select auth.uid())=any(participants))
  or (audience='public' and not private.blocked(owner) and (
    post_id is null or private.can_read_post(post_id)
    or (resource='post' and payload->>'deleted'='true')
    or (payload->>'deleted'='true' and not private.post_exists(post_id))
  ))
);
