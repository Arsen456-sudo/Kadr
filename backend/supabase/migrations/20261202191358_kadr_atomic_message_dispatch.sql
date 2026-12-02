-- One authenticated transaction: create once, or return the original acknowledgement.
-- Invoker security deliberately preserves the existing RLS, follow, block and asset checks.
create function public.send_chat_message(peer uuid, message jsonb) returns jsonb
language plpgsql security invoker set search_path='' as $$
declare
 actor uuid := (select auth.uid()); message_id uuid; previous public.messages; value jsonb; field text;
begin
 if actor is null then raise exception 'Account required' using errcode='42501'; end if;
 if peer is null or jsonb_typeof(message)<>'object' or jsonb_typeof(message->'text') is distinct from 'string'
    or length(btrim(message->>'text',E' \t\n\r')) not between 1 and 4000
 then raise exception 'Invalid message' using errcode='22023'; end if;
 message_id := (message->>'id')::uuid;
 if message_id is null then raise exception 'Missing message identity' using errcode='22023'; end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(message_id::text, 739021));
 select * into previous from public.messages where id=message_id;
 if found then
  if previous.owner<>actor or previous.recipient<>peer then
   raise exception 'Message identity conflict' using errcode='23505';
  end if;
  foreach field in array array['text','attachmentFile','attachmentKind','replyTo','postID'] loop
   if nullif(previous.data->field,'null'::jsonb) is distinct from nullif(message->field,'null'::jsonb) then
    raise exception 'Message identity conflict' using errcode='23505';
   end if;
  end loop;
  return jsonb_build_object('message',previous.data,'created',false);
 end if;
 value := jsonb_strip_nulls(jsonb_build_object(
  'id',message_id,'senderID',actor,'recipientID',peer,'text',message->'text',
  'createdAt',extract(epoch from clock_timestamp())-978307200,
  'attachmentFile',message->'attachmentFile','attachmentKind',message->'attachmentKind',
  'replyTo',message->'replyTo','postID',message->'postID'));
 perform public.apply_sync_batch(jsonb_build_array(jsonb_build_object(
  'owner',actor,'resource','message','entityID',message_id,'payload',value)));
 select data into value from public.messages where id=message_id and owner=actor and recipient=peer;
 if value is null then raise exception 'Acknowledgement missing' using errcode='40001'; end if;
 return jsonb_build_object('message',value,'created',true);
end;
$$;
revoke all on function public.send_chat_message(uuid,jsonb) from public, anon;
grant execute on function public.send_chat_message(uuid,jsonb) to authenticated;
