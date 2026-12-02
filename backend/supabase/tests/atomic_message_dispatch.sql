-- No test messages are committed or delivered: every fixture is rolled back.
begin;
insert into auth.users(id,aud,role,email,created_at,updated_at) values
('f2daaf20-8045-4de9-bda5-4c1ac4e496aa','authenticated','authenticated','kadr-atomic-a@example.invalid',now(),now()),
('bb6e3564-0d10-4c22-aed7-f8ad0ccae800','authenticated','authenticated','kadr-atomic-b@example.invalid',now(),now()),
('8c874307-beb6-42b0-b234-6bc53ca3a112','authenticated','authenticated','kadr-atomic-c@example.invalid',now(),now());
insert into public.profiles(id,handle,name) values
('f2daaf20-8045-4de9-bda5-4c1ac4e496aa','atomic_ci_a','A'),
('bb6e3564-0d10-4c22-aed7-f8ad0ccae800','atomic_ci_b','B'),
('8c874307-beb6-42b0-b234-6bc53ca3a112','atomic_ci_c','C');
set local role authenticated;
select set_config('request.jwt.claim.sub','f2daaf20-8045-4de9-bda5-4c1ac4e496aa',true);
insert into public.follows(owner,followed) values('f2daaf20-8045-4de9-bda5-4c1ac4e496aa','bb6e3564-0d10-4c22-aed7-f8ad0ccae800');
do $$
declare first jsonb; retry jsonb; payload jsonb := '{"id":"fcfa522b-a741-4034-80fd-c49ac8ef9242","text":"Atomic test"}';
begin
 first:=public.send_chat_message('bb6e3564-0d10-4c22-aed7-f8ad0ccae800',payload);
 retry:=public.send_chat_message('bb6e3564-0d10-4c22-aed7-f8ad0ccae800',payload);
 if first->>'created'<>'true' or retry->>'created'<>'false' or first->'message'<>retry->'message' then raise exception 'Unstable acknowledgement'; end if;
 if (select count(*) from public.messages where id=(payload->>'id')::uuid)<>1 then raise exception 'Duplicate message'; end if;
 begin
  perform public.send_chat_message('bb6e3564-0d10-4c22-aed7-f8ad0ccae800',payload||'{"replyTo":"73c375fa-ef6f-46ce-a5e1-d8feb340f3e4"}');
  raise exception 'Conflicting metadata accepted';
 exception when unique_violation then null;
 end;
 perform public.send_chat_message('f2daaf20-8045-4de9-bda5-4c1ac4e496aa','{"id":"73c375fa-ef6f-46ce-a5e1-d8feb340f3e4","text":"Saved"}');
end $$;
select set_config('request.jwt.claim.sub','8c874307-beb6-42b0-b234-6bc53ca3a112',true);
do $$ begin
 begin
  perform public.send_chat_message('bb6e3564-0d10-4c22-aed7-f8ad0ccae800','{"id":"8f695de2-744b-491f-b263-6ec31a5e9a4d","text":"Forbidden"}');
  raise exception 'Follow/participant policy bypassed';
 exception when insufficient_privilege then null;
 end;
 if exists(select 1 from public.messages where id='fcfa522b-a741-4034-80fd-c49ac8ef9242') then raise exception 'Private message leaked'; end if;
end $$;
select 'atomic_message_dispatch_passed' as result;
rollback;
