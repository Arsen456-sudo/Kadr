-- All identities, changes, reports and audit fixtures are rolled back.
begin;
insert into auth.users(id,aud,role,email,email_confirmed_at,created_at,updated_at) values
('f2daaf20-8045-4de9-bda5-4c1ac4e496aa','authenticated','authenticated','kadr-governance-owner@example.invalid',now(),now(),now()),
('bb6e3564-0d10-4c22-aed7-f8ad0ccae800','authenticated','authenticated','kadr-governance-user@example.invalid',now(),now(),now());
insert into public.profiles(id,handle,name) values('f2daaf20-8045-4de9-bda5-4c1ac4e496aa','governance_ci_a','A'),('bb6e3564-0d10-4c22-aed7-f8ad0ccae800','governance_ci_b','B');
insert into public.account_roles(user_id,role) values('f2daaf20-8045-4de9-bda5-4c1ac4e496aa','owner');
select set_config('request.jwt.claim.sub','bb6e3564-0d10-4c22-aed7-f8ad0ccae800',true);
insert into public.assets(name,owner,bytes,content_type,ready) values('governance-fixture.mp4','bb6e3564-0d10-4c22-aed7-f8ad0ccae800',1,'video/mp4',true);
insert into public.posts(id,owner,data) values('governance-fixture-post','bb6e3564-0d10-4c22-aed7-f8ad0ccae800','{"file":"governance-fixture.mp4","caption":"Fixture","credit":"Fixture"}');
set local role authenticated;
select set_config('request.jwt.claim.sub','bb6e3564-0d10-4c22-aed7-f8ad0ccae800',true);
do $$ begin
 if public.account_governance('{"op":"access"}')->>'role'<>'user' then raise exception 'Default role is not user'; end if;
 update public.profiles set data=data||'{"accountRole":"owner"}'::jsonb where id=auth.uid();
 if public.profile_role(auth.uid())<>'user' then raise exception 'Editable profile forged a role'; end if;
 begin
  perform public.account_governance('{"op":"set_role","identifier":"bb6e3564-0d10-4c22-aed7-f8ad0ccae800","role":"owner"}');
  raise exception 'Self escalation accepted';
 exception when insufficient_privilege then null; end;
 begin
  update public.account_roles set role='owner'; raise exception 'Direct role write accepted';
 exception when insufficient_privilege then null; end;
 begin
  perform public.account_governance('{"op":"release_policy","platform":"ios","latestVersion":"99.0.0"}');
  raise exception 'Unprivileged update accepted';
 exception when insufficient_privilege then null; end;
 perform public.account_governance('{"op":"report","targetType":"account","targetID":"f2daaf20-8045-4de9-bda5-4c1ac4e496aa","reason":"Testing report"}');
end $$;
select set_config('request.jwt.claim.sub','f2daaf20-8045-4de9-bda5-4c1ac4e496aa',true);
select public.account_governance('{"op":"set_role","identifier":"kadr-governance-user@example.invalid","role":"admin"}');
select set_config('request.jwt.claim.sub','bb6e3564-0d10-4c22-aed7-f8ad0ccae800',true);
do $$ begin
 if public.account_governance('{"op":"access"}')->>'role'<>'admin' then raise exception 'Verified email assignment failed'; end if;
 begin
  perform public.account_governance('{"op":"set_role","identifier":"bb6e3564-0d10-4c22-aed7-f8ad0ccae800","role":"owner"}');
  raise exception 'Admin escalation accepted'; exception when insufficient_privilege then null; end;
end $$;
select set_config('request.jwt.claim.sub','f2daaf20-8045-4de9-bda5-4c1ac4e496aa',true);
select public.account_governance('{"op":"hide_post","postID":"governance-fixture-post","reason":"Test hidden","expiresAt":"2099-01-01T00:00:00Z"}');
set local role anon;
select set_config('request.jwt.claim.sub','',true);
do $$ begin
 if exists(select 1 from public.posts where id='governance-fixture-post') or private.can_read_asset('governance-fixture.mp4') then raise exception 'Hidden post or asset leaked'; end if;
end $$;
reset role;
update public.post_moderation set expires_at=now()-interval '1 second' where post_id='governance-fixture-post';
set local role anon;
select public.runtime_configuration('ios');
do $$ begin
 if not exists(select 1 from public.posts where id='governance-fixture-post') then raise exception 'Expired hide did not restore post'; end if;
end $$;
set local role authenticated;
select set_config('request.jwt.claim.sub','f2daaf20-8045-4de9-bda5-4c1ac4e496aa',true);
select public.account_governance('{"op":"restrict","userID":"bb6e3564-0d10-4c22-aed7-f8ad0ccae800","scope":"messaging","reason":"Test restriction","expiresAt":"2099-01-01T00:00:00Z"}');
select set_config('request.jwt.claim.sub','bb6e3564-0d10-4c22-aed7-f8ad0ccae800',true);
do $$ declare key uuid; begin
 select id into key from public.account_restrictions where user_id=auth.uid();
 perform public.account_governance(jsonb_build_object('op','appeal','restrictionID',key,'reason','Please review'));
 begin
  perform public.send_chat_message(auth.uid(),'{"id":"73c375fa-ef6f-46ce-a5e1-d8feb340f3e4","text":"Blocked test"}');
  raise exception 'Restriction bypassed'; exception when insufficient_privilege then null; end;
end $$;
select set_config('request.jwt.claim.sub','f2daaf20-8045-4de9-bda5-4c1ac4e496aa',true);
do $$ declare key uuid; begin
 select id into key from public.moderation_appeals where appellant='bb6e3564-0d10-4c22-aed7-f8ad0ccae800';
 perform public.account_governance(jsonb_build_object('op','resolve_appeal','id',key,'status','accepted','response','Restored'));
 if private.restricted('bb6e3564-0d10-4c22-aed7-f8ad0ccae800','messaging') then raise exception 'Accepted appeal did not revoke restriction'; end if;
end $$;
set local role anon;
select public.runtime_configuration('ios');
do $$ begin
 begin perform public.account_governance('{"op":"access"}');raise exception 'Anonymous governance accepted';exception when insufficient_privilege then null;end;
end $$;
reset role;
select set_config('request.jwt.claim.sub','f2daaf20-8045-4de9-bda5-4c1ac4e496aa',true);
set local role authenticated;
select public.account_governance('{"op":"set_role","identifier":"kadr-governance-pending@example.invalid","role":"moderator"}');
reset role;
insert into auth.users(id,aud,role,email,created_at,updated_at) values('8c874307-beb6-42b0-b234-6bc53ca3a112','authenticated','authenticated','kadr-governance-pending@example.invalid',now(),now());
set local role authenticated;
select set_config('request.jwt.claim.sub','8c874307-beb6-42b0-b234-6bc53ca3a112',true);
do $$ begin
 if public.account_governance('{"op":"access"}')->>'role'<>'user' then raise exception 'Unverified email claimed invitation'; end if;
end $$;
reset role;
update auth.users set email_confirmed_at=now() where id='8c874307-beb6-42b0-b234-6bc53ca3a112';
set local role authenticated;
do $$ begin
 if public.account_governance('{"op":"access"}')->>'role'<>'moderator' then raise exception 'Verified invitation not claimed'; end if;
end $$;
reset role;
delete from public.account_roles where user_id='8c874307-beb6-42b0-b234-6bc53ca3a112';
set local role authenticated;
do $$ begin
 if public.account_governance('{"op":"access"}')->>'role'<>'user' then raise exception 'Claimed invitation reused'; end if;
end $$;
select 'account_governance_passed' as result;
rollback;
