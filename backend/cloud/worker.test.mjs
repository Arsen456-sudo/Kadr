import test from 'node:test';
import assert from 'node:assert/strict';
import worker from './worker.mjs';
import {compareVersions} from './compatibility.mjs';
import {diagnosticCode} from './failures.mjs';
const owner='f2daaf20-8045-4de9-bda5-4c1ac4e496aa';
const peer='bb6e3564-0d10-4c22-aed7-f8ad0ccae800';
const id='fcfa522b-a741-4034-80fd-c49ac8ef9242';
const token='header.'+Buffer.from(JSON.stringify({exp:Date.now()/1000+3600})).toString('base64url')+'.signature';
const env={SUPABASE_URL:'https://database.test',SUPABASE_PUBLISHABLE_KEY:'public-key',ASSET_SIGNING_SECRET:'x'.repeat(48)};
const json=value=>new Response(JSON.stringify(value),{headers:{'Content-Type':'application/json'}});
async function request(path,{method='GET',body,existing=[],reactions=[],onRPC,authorized=true,platform="ios",features={ios:true,android:true},syncRecords=[],onGovernance}={}) {
 const previous=globalThis.fetch; let current=existing;
 globalThis.fetch=async(input,options={})=>{
  const url=new URL(input);
  assert.equal(url.origin,'https://database.test','No external requests during worker checks');
  if(url.pathname==='/auth/v1/user')return json({id:owner});
  if(url.pathname==='/rest/v1/app_features'){const platform=url.searchParams.get('platform').replace('eq.','');return json([{inbox_enabled:features[platform],updated_at:'2026-12-02T00:00:00Z'}]);}
  if(url.pathname==='/rest/v1/app_release_policy')return json([{minimum_version:'0.0.0'}]);
  if(url.pathname==='/rest/v1/rpc/runtime_configuration')return json({platform:JSON.parse(options.body).client_platform,policy:{minimum_version:'0.0.0'},releases:[],appearance:[]});
  if(url.pathname==='/rest/v1/rpc/profile_role')return json('user');
  if(url.pathname==='/rest/v1/rpc/pull_sync')return json({records:syncRecords,cursor:42});
  assert.equal(options.headers.Authorization,`Bearer ${token}`,'Database requests must retain caller scope');
  if(url.pathname==='/rest/v1/rpc/account_governance')return json(onGovernance?.(JSON.parse(options.body).command) ?? {role:'user'});
  if(url.pathname==='/rest/v1/rpc/send_chat_message'){
   const value=JSON.parse(options.body);const body=value.message;const row=current.find(r=>r.data.id===body.id);
   if(row){
    const same=row.owner===owner && row.recipient===value.peer && ['text','attachmentFile','attachmentKind','replyTo','postID'].every(k=>(row.data[k]??null)===(body[k]??null));
    if(!same)return new Response(JSON.stringify({code:'23505'}),{status:409});
    return json({message:row.data,created:false});
   }
   const message={...body,id:body.id,senderID:owner,recipientID:value.peer,createdAt:Date.now()/1000-978307200};
   onRPC?.({items:[{owner,resource:'message',entityID:message.id,payload:message}]});
   current=[{data:message,owner,recipient:value.peer}];return json({message,created:true});
  }
  if(url.pathname==='/rest/v1/messages')return json(current);
  if(url.pathname==='/rest/v1/message_reactions')return json(reactions);
  if(url.pathname==='/rest/v1/rpc/apply_sync_batch'){const value=JSON.parse(options.body);onRPC?.(value);const message=value.items[0].payload;current=[{data:message,owner:message.senderID,recipient:message.recipientID}];return json(null);}
  throw new Error('Unexpected database call '+url.pathname);
 };
 try{return await worker.fetch(new Request('https://api.test'+path,{method,headers:{...(authorized?{Authorization:`Bearer ${token}`} : {}),...(platform?{'X-Kadr-Platform':platform}:{}),'Content-Type':'application/json'},body:body?JSON.stringify(body):undefined}),env);}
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


test('Availability is public, read-only configuration for an explicit platform',async()=>{
 const response=await request('/features?platform=ios',{authorized:false,features:{ios:false,android:true}});
 assert.equal(response.status,200);assert.equal((await response.json()).inboxEnabled,false);
 const android=await request('/features?platform=android',{authorized:false,features:{ios:false,android:true}});
 assert.equal((await android.json()).inboxEnabled,true);
});
test('Disabling iOS messaging does not disable Android messaging',async()=>{
 const features={ios:false,android:true};let writes=0;
 const ios=await request(`/conversations/${peer}/messages`,{method:'POST',body:{id,text:'Hello'},features,platform:'ios',onRPC:()=>writes++});
 assert.equal(ios.status,503);assert.equal((await ios.json()).code,'inbox_disabled');assert.equal(writes,0);
 const android=await request(`/conversations/${peer}/messages`,{method:'POST',body:{id,text:'Hello'},features,platform:'android'});
 assert.equal(android.status,201);
});
test('Disabling Android messaging leaves iOS available and blocks existing chat routes',async()=>{
 const features={ios:true,android:false};
 assert.equal((await request(`/conversations/${peer}/messages`,{features,platform:'android'})).status,503);
 assert.equal((await request(`/conversations/${peer}/messages`,{features,platform:'ios'})).status,200);
});
test('Disabled message mutations are rejected without silently acknowledging a mixed batch',async()=>{
 let writes=0;const mutation={owner,resource:'message',entityID:id,payload:Buffer.from(JSON.stringify({id,text:'Hello'})).toString('base64')};
 const result=await request('/sync',{method:'POST',body:[mutation],features:{ios:false,android:true},onRPC:()=>writes++});
 assert.equal(result.status,503);assert.equal(writes,0);
});
test('Public sync continues while message data is hidden and its cursor still advances',async()=>{
 const syncRecords=[{owner,resource:'message',entityID:id,payload:{id,text:'Private'}},{owner,resource:'following',entityID:owner,payload:{ids:[]}}];
 const response=await request('/sync?after=0',{features:{ios:false,android:true},syncRecords});
 assert.equal(response.status,200);const page=await response.json();assert.equal(page.cursor,42);assert.deepEqual(page.records.map(x=>x.resource),['following']);
});

test('Error reports use stable codes and matching sanitized correlation IDs',async()=>{
 const response=await request(`/conversations/${peer}/messages`,{features:{ios:false,android:true}});
 const body=await response.json();assert.equal(body.diagnosticCode,'KDR-7001');assert.equal(body.retryable,false);assert.equal(body.protocolVersion,2);
 assert.equal(body.requestId,response.headers.get('X-Kadr-Request-ID'));assert.match(body.requestId,/^[0-9a-f-]{36}$/);
 assert.equal(body.source,'SERVER');assert.equal(body.stack,undefined);
});
test('Permission failures are terminal rather than silently retried',async()=>{
 const response=await request(`/conversations/${peer}/messages`,{authorized:false});const body=await response.json();
 assert.equal(body.diagnosticCode,'KDR-2001');assert.equal(body.source,'AUTH');assert.equal(body.retryable,false);
});

test('Runtime catalog is public and platform specific',async()=>{
 const response=await request('/runtime?platform=android',{authorized:false});assert.equal(response.status,200);assert.equal((await response.json()).platform,'android');
 assert.equal((await request('/runtime?platform=web',{authorized:false})).status,400);
});
test('Account access and governance retain authenticated caller scope',async()=>{
 assert.equal((await request('/account/access',{authorized:false})).status,401);
 let command;const response=await request('/governance',{method:'POST',body:{op:'report',targetType:'account',targetID:peer,reason:'Spam'},onGovernance:v=>{command=v;return {id}}});
 assert.equal(response.status,200);assert.equal(command.op,'report');assert.equal(command.targetID,peer);
});

test('Minimum-version comparisons are numeric and malformed clients fail closed',()=>{
 assert.equal(compareVersions('0.7.13','0.7.12'),1);assert.equal(compareVersions('0.7.9','0.7.12'),-1);
 assert.equal(compareVersions('0.10.0','0.9.99'),1);assert.equal(compareVersions('0.7.12','0.7.12'),0);
 assert.equal(compareVersions(null,'0.7.12'),null);assert.equal(diagnosticCode(426,'update_required'),'KDR-8001');
});
