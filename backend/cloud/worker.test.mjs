import test from 'node:test';
import assert from 'node:assert/strict';
import worker from './worker.mjs';
const owner='f2daaf20-8045-4de9-bda5-4c1ac4e496aa';
const peer='bb6e3564-0d10-4c22-aed7-f8ad0ccae800';
const id='fcfa522b-a741-4034-80fd-c49ac8ef9242';
const token='header.'+Buffer.from(JSON.stringify({exp:Date.now()/1000+3600})).toString('base64url')+'.signature';
const env={SUPABASE_URL:'https://database.test',SUPABASE_PUBLISHABLE_KEY:'public-key',ASSET_SIGNING_SECRET:'x'.repeat(48)};
const json=value=>new Response(JSON.stringify(value),{headers:{'Content-Type':'application/json'}});
async function request(path,{method='GET',body,existing=[],reactions=[],onRPC,authorized=true}={}) {
 const previous=globalThis.fetch; let current=existing;
 globalThis.fetch=async(input,options={})=>{
  const url=new URL(input);
  assert.equal(url.origin,'https://database.test','No external requests during worker checks');
  if(url.pathname==='/auth/v1/user')return json({id:owner});
  assert.equal(options.headers.Authorization,`Bearer ${token}`,'Database requests must retain caller scope');
  if(url.pathname==='/rest/v1/messages')return json(current);
  if(url.pathname==='/rest/v1/message_reactions')return json(reactions);
  if(url.pathname==='/rest/v1/rpc/apply_sync_batch'){const value=JSON.parse(options.body);onRPC?.(value);const message=value.items[0].payload;current=[{data:message,owner:message.senderID,recipient:message.recipientID}];return json(null);}
  throw new Error('Unexpected database call '+url.pathname);
 };
 try{return await worker.fetch(new Request('https://api.test'+path,{method,headers:{...(authorized?{Authorization:`Bearer ${token}`} : {}),'Content-Type':'application/json'},body:body?JSON.stringify(body):undefined}),env);}
 finally{globalThis.fetch=previous;}
}
test('Complete messages keep attachment, reply and post metadata in one server write',async()=>{
 let saved;
 const body={id,text:'Photo',attachmentFile:'photo.jpg',attachmentKind:'photo',replyTo:peer,postID:'post-1'};
 const response=await request(`/conversations/${peer}/messages`,{method:'POST',body,onRPC:value=>saved=value.items[0]});
 assert.equal(response.status,201);assert.equal(saved.resource,'message');assert.equal(saved.owner,owner);
 assert.equal(saved.payload.attachmentFile,'photo.jpg');assert.equal(saved.payload.replyTo,peer);assert.equal(saved.payload.postID,'post-1');
 const result=await response.json();assert.equal(result.senderID,owner);assert.equal(result.recipientID,peer);assert.match(result.attachmentRemoteURL,/ticket=/);
});
test('A lost acknowledgement can be retried without rewriting the message or timestamp',async()=>{
 const message={id,text:'Hello',senderID:owner,recipientID:peer,createdAt:1234};let writes=0;
 const response=await request(`/conversations/${peer}/messages`,{method:'POST',body:{id,text:'Hello'},existing:[{owner,recipient:peer,data:message}],onRPC:()=>writes++});
 assert.equal(response.status,200);assert.equal((await response.json()).createdAt,1234);assert.equal(writes,0);
});
test('Retrying a message ID with another payload is rejected',async()=>{
 const response=await request(`/conversations/${peer}/messages`,{method:'POST',body:{id,text:'Changed'},existing:[{owner,recipient:peer,data:{id,text:'Original'}}]});
 assert.equal(response.status,409);
});
test('Saved Messages use the authenticated owner as both participants',async()=>{
 let saved;
 const response=await request(`/conversations/${owner}/messages`,{method:'POST',body:{id,text:'Private note',senderID:peer},onRPC:value=>saved=value.items[0].payload});
 assert.equal(response.status,201);assert.equal(saved.senderID,owner);assert.equal(saved.recipientID,owner);
});
test('Read messages include current reactions rather than a stale local copy',async()=>{
 const response=await request(`/conversations/${peer}/messages`,{existing:[{owner,data:{id,text:'Hello'}}],reactions:[{owner:peer,message_id:id,emoji:'👍'}]});
 assert.equal(response.status,200);assert.equal((await response.json())[0].reactions[peer.toUpperCase()],'👍');
});
test('Anonymous callers cannot access conversation history',async()=>{
 const response=await request(`/conversations/${peer}/messages`,{authorized:false});assert.equal(response.status,401);
});
