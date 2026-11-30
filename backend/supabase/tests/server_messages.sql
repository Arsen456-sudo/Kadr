-- Ephemeral fixtures: every user, message and sync event is rolled back.
begin;
insert into auth.users(id,aud,role,email,created_at,updated_at) values
('f2daaf20-8045-4de9-bda5-4c1ac4e496aa','authenticated','authenticated','kadr-ci-a@example.invalid',now(),now()),
('bb6e3564-0d10-4c22-aed7-f8ad0ccae800','authenticated','authenticated','kadr-ci-b@example.invalid',now(),now()),
('8c874307-beb6-42b0-b234-6bc53ca3a112','authenticated','authenticated','kadr-ci-c@example.invalid',now(),now());
insert into public.profiles(id,handle,name) values
('f2daaf20-8045-4de9-bda5-4c1ac4e496aa','ci_f2daaf208045','Test A'),
('bb6e3564-0d10-4c22-aed7-f8ad0ccae800','ci_bb6e35640d10','Test B'),
('8c874307-beb6-42b0-b234-6bc53ca3a112','ci_8c874307beb6','Test C');
set local role authenticated;
select set_config('request.jwt.claim.sub','f2daaf20-8045-4de9-bda5-4c1ac4e496aa',true);
insert into public.follows(owner,followed) values ('f2daaf20-8045-4de9-bda5-4c1ac4e496aa','bb6e3564-0d10-4c22-aed7-f8ad0ccae800');
insert into public.messages(id,owner,recipient,data) values
('fcfa522b-a741-4034-80fd-c49ac8ef9242','f2daaf20-8045-4de9-bda5-4c1ac4e496aa','bb6e3564-0d10-4c22-aed7-f8ad0ccae800','{"text":"Test direct message"}'),
('73c375fa-ef6f-46ce-a5e1-d8feb340f3e4','f2daaf20-8045-4de9-bda5-4c1ac4e496aa','f2daaf20-8045-4de9-bda5-4c1ac4e496aa','{"text":"Private saved note"}');
do $$ begin
 if (select count(*) from public.messages where id in ('fcfa522b-a741-4034-80fd-c49ac8ef9242','73c375fa-ef6f-46ce-a5e1-d8feb340f3e4'))<>2 then raise exception 'Owner must see both messages'; end if;
end $$;
select set_config('request.jwt.claim.sub','bb6e3564-0d10-4c22-aed7-f8ad0ccae800',true);
do $$ begin
 if (select count(*) from public.messages where id='fcfa522b-a741-4034-80fd-c49ac8ef9242')<>1 then raise exception 'Recipient must see the direct message'; end if;
 if exists(select 1 from public.messages where id='73c375fa-ef6f-46ce-a5e1-d8feb340f3e4') then raise exception 'Saved note leaked to recipient'; end if;
end $$;
insert into public.message_reactions(owner,message_id,emoji) values ('bb6e3564-0d10-4c22-aed7-f8ad0ccae800','fcfa522b-a741-4034-80fd-c49ac8ef9242','test');
select set_config('request.jwt.claim.sub','8c874307-beb6-42b0-b234-6bc53ca3a112',true);
do $$ begin
 if exists(select 1 from public.messages where id in ('fcfa522b-a741-4034-80fd-c49ac8ef9242','73c375fa-ef6f-46ce-a5e1-d8feb340f3e4')) then raise exception 'Conversation leaked to outsider'; end if;
 if exists(select 1 from public.message_reactions where message_id='fcfa522b-a741-4034-80fd-c49ac8ef9242') then raise exception 'Reaction leaked to outsider'; end if;
 if private.can_message('bb6e3564-0d10-4c22-aed7-f8ad0ccae800') then raise exception 'Follow gate bypassed'; end if;
 begin
  insert into public.messages(id,owner,recipient,data) values(gen_random_uuid(),'8c874307-beb6-42b0-b234-6bc53ca3a112','bb6e3564-0d10-4c22-aed7-f8ad0ccae800','{"text":"Forbidden"}');
  raise exception 'Unfollowed sender unexpectedly accepted';
 exception when insufficient_privilege then null;
 end;
end $$;
select set_config('request.jwt.claim.sub','f2daaf20-8045-4de9-bda5-4c1ac4e496aa',true);
update public.messages set data=data||'{"text":"Edited note","edited":true}' where id='73c375fa-ef6f-46ce-a5e1-d8feb340f3e4';
do $$ begin
 if (select data->>'text' from public.messages where id='73c375fa-ef6f-46ce-a5e1-d8feb340f3e4')<>'Edited note' then raise exception 'Saved note edit failed'; end if;
end $$;
delete from public.messages where id='73c375fa-ef6f-46ce-a5e1-d8feb340f3e4';
do $$ begin
 if exists(select 1 from public.messages where id='73c375fa-ef6f-46ce-a5e1-d8feb340f3e4') then raise exception 'Saved note deletion failed'; end if;
end $$;
rollback;
