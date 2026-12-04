import { errorResponse } from './failures.mjs';
import { compareVersions } from './compatibility.mjs';
// No privileged Supabase key: every database request runs as its real caller.
const CHUNK_BYTES = 8 * 1024 * 1024;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const FILE = /^[A-Za-z0-9][A-Za-z0-9._-]{0,199}$/;
const encoder = new TextEncoder();
const decoder = new TextDecoder('utf-8', { fatal: true });
const validatedSessions = new Map();
const displayedRoles = new Map();
const releasePolicies = new Map();
async function requireSupportedVersion(env,request) {
  const platform=clientPlatform(request); if(!platform)return;
  const key=`${env.SUPABASE_URL}/${platform}`;let policy=releasePolicies.get(key);
  if(!policy||policy.until<Date.now()) {
    const rows=await database(env,'',restPath('app_release_policy',{select:'minimum_version',platform:`eq.${platform}`,limit:1}));
    policy={minimum:rows[0]?.minimum_version??'0.0.0',until:Date.now()+15000};releasePolicies.set(key,policy);
  }
  if(policy.minimum==='0.0.0')return;
  const comparison=compareVersions(request.headers.get('X-Kadr-Version'),policy.minimum);
  if(comparison===null||comparison<0)throw new APIError(426,'App update required.','update_required');
}
let signingSecret, signingKey;
class APIError extends Error { constructor(status, message, code) { super(message); this.status = status; this.code = code; } }
const json = (body, status = 200) => new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff' } });
function bytes64(value) { let output = ''; for (let i = 0; i < value.length; i += 8192) output += String.fromCharCode(...value.subarray(i, i + 8192)); return btoa(output); }
function from64(value) { return Uint8Array.from(atob(value), c => c.charCodeAt(0)); }
const b64url = bytes => bytes64(bytes).replaceAll('+', '-').replaceAll('/', '_').replace(/=+$/, '');
const unurl64 = text => from64(text.replaceAll('-', '+').replaceAll('_', '/') + '='.repeat((4 - text.length % 4) % 4));
const swiftNow = () => Date.now() / 1000 - 978307200;
function uuid(value) { if (typeof value !== 'string' || !UUID.test(value)) throw new APIError(400, 'Некоректний ідентифікатор.'); return value.toLowerCase(); }
function fileName(value) { if (!FILE.test(value) || value.includes('..')) throw new APIError(400, 'Некоректне ім’я файлу.'); return value; }
async function bodyJSON(request, limit = 8000000) {
  const announced = Number(request.headers.get('Content-Length'));
  if (announced > limit) throw new APIError(413, 'Запит надто великий.');
  const reader = request.body?.getReader();
  if (!reader) throw new APIError(400, 'Порожній запит.');
  let size = 0; const chunks = [];
  try {
    while (true) { const { value, done } = await reader.read(); if (done) break; size += value.byteLength; if (size > limit) { await reader.cancel(); throw new APIError(413, 'Запит надто великий.'); } chunks.push(value); }
    const data = new Uint8Array(size); let offset = 0;
    for (const chunk of chunks) { data.set(chunk, offset); offset += chunk.byteLength; }
    return JSON.parse(decoder.decode(data));
  } catch (error) { if (error instanceof APIError) throw error; throw new APIError(400, 'Некоректний JSON.'); }
}
async function database(env, token, path, method = 'GET', body) {
  const headers = { apikey: env.SUPABASE_PUBLISHABLE_KEY, 'Content-Type': 'application/json', Prefer: 'return=representation' };
  if (token) headers.Authorization = `Bearer ${token}`;
  if (method === 'POST' && path.startsWith('follows?')) headers.Prefer += ',resolution=ignore-duplicates';
  const response = await fetch(`${env.SUPABASE_URL}/rest/v1/${path}`, { method, headers, body: body === undefined ? undefined : JSON.stringify(body) });
  const value = await response.json().catch(() => null);
  if (!response.ok) {
    if (value?.code === '23505') throw new APIError(409, 'Цей нікнейм або ідентифікатор уже зайнятий. Зміни хоча б один символ.');
    if ([401, 403].includes(response.status) || value?.code === '42501') throw new APIError(403, 'Недостатньо прав для цієї дії.');
    if (response.status === 429) throw new APIError(429, 'Request rate limited.');
    if (response.status >= 500 || ['40001', '40P01'].includes(value?.code)) throw new APIError(503, 'Сервер тимчасово недоступний.');
    throw new APIError(400, value?.message?.slice(0, 240) || 'Не вдалося виконати дію.');
  }
  return value;
}
async function rpc(env, token, name, args = {}) {
  const value = await database(env, token, `rpc/${name}`, 'POST', args);
  if (['register_asset', 'asset_progress', 'asset_upload_status'].includes(name) && Array.isArray(value)) return value[0];
  return value;
}
function restPath(table, params) { const url = new URL(`https://placeholder/${table}`); for (const [key, value] of Object.entries(params)) if (value !== undefined) url.searchParams.set(key, String(value)); return url.pathname.slice(1) + url.search; }
async function identity(env, request, required = true) {
  const header = request.headers.get('Authorization');
  if (!header) { if (required) throw new APIError(401, 'Спочатку увійди в акаунт.'); return { token: null, id: null }; }
  const match = /^Bearer ([A-Za-z0-9_.-]{20,12000})$/.exec(header);
  if (!match) throw new APIError(401, 'Некоректна сесія.');
  const token = match[1]; const cached = validatedSessions.get(token);
  if (cached?.until > Date.now()) return { token, id: cached.id };
  const response = await fetch(`${env.SUPABASE_URL}/auth/v1/user`, { headers: { apikey: env.SUPABASE_PUBLISHABLE_KEY, Authorization: `Bearer ${token}` } });
  if (!response.ok) throw new APIError(401, 'Сесія закінчилася. Увійди знову.');
  const user = await response.json();
  if (user.is_anonymous) throw new APIError(401, 'Для цієї дії потрібен повноцінний акаунт.');
  const id = uuid(user.id);
  if (validatedSessions.size > 500) validatedSessions.clear();
  const claims = JSON.parse(decoder.decode(unurl64(token.split('.')[1])));
  validatedSessions.set(token, { id, until: Math.min(Date.now() + 15000, Number(claims.exp) * 1000) });
  return { token, id };
}
async function hmacKey(env) {
  if (!env.ASSET_SIGNING_SECRET || env.ASSET_SIGNING_SECRET.length < 40) throw new APIError(503, 'Сховище ще налаштовується.');
  if (signingSecret !== env.ASSET_SIGNING_SECRET) {
    signingKey = await crypto.subtle.importKey('raw', encoder.encode(env.ASSET_SIGNING_SECRET), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign', 'verify']); signingSecret = env.ASSET_SIGNING_SECRET;
  }
  return signingKey;
}
async function mediaLink(env, origin, name, owner, isPublic) {
  const payload = b64url(encoder.encode(JSON.stringify({ n: name, o: owner, p: isPublic, exp: Math.floor(Date.now() / 1000) + (isPublic ? 86400 : 900) })));
  const signature = await crypto.subtle.sign('HMAC', await hmacKey(env), encoder.encode(payload));
  return `${origin}/assets/${encodeURIComponent(name)}?ticket=${payload}.${b64url(new Uint8Array(signature))}`;
}
async function ticket(env, value, name) {
  try {
    if (typeof value !== 'string' || value.length > 2000) return null;
    const [payload, signature, extra] = value.split('.'); if (extra || !payload || !signature) return null;
    if (!await crypto.subtle.verify('HMAC', await hmacKey(env), unurl64(signature), encoder.encode(payload))) return null;
    const claims = JSON.parse(decoder.decode(unurl64(payload)));
    if (claims.n !== name || !UUID.test(claims.o) || claims.exp <= Date.now() / 1000) return null;
    return claims;
  } catch { return null; }
}
async function decorate(env, token, origin, payload, resource, actor) {
  const value = structuredClone(payload); if (value.deleted) return value;
  const isPublic = resource === 'profile' || (resource === 'post' && !value.options?.onlyMe && !value.isDraft);
  const link = name => mediaLink(env, origin, name, actor, isPublic);
  if (resource === 'profile') {
    const key = `${env.SUPABASE_URL}/${actor}`; let role = displayedRoles.get(key);
    if (!role || role.until < Date.now()) {
      role = {value:await rpc(env,token,'profile_role',{profile_id:actor}),until:Date.now()+15000};
      if (displayedRoles.size>1000) displayedRoles.clear();
      displayedRoles.set(key,role);
    }
    value.accountRole = ['owner','admin','moderator'].includes(role.value) ? role.value : 'user';
    for (const [file, remote] of [['bannerFile', 'bannerRemoteURL'], ['portraitFile', 'portraitRemoteURL'], ['avatarVideoFile', 'avatarVideoRemoteURL']]) if (value[file]) value[remote] = await link(value[file]);
  } else if (['post', 'privatePost', 'draft'].includes(resource)) {
    if (value.media) for (const item of value.media) item.remoteURL = await link(item.file);
  } else if (resource === 'message' && value.attachmentFile) value.attachmentRemoteURL = await link(value.attachmentFile);
  return value;
}
async function assetRow(env, token, name) {
  const rows = await database(env, token, restPath('assets', { select: 'name,owner,bytes,content_type,ready', name: `eq.${name}`, limit: 1 }));
  return rows[0];
}
async function serveAsset(env, request, url, name) {
  const capability = await ticket(env, url.searchParams.get('ticket'), name);
  let row;
  if (capability && !capability.p) row = { name, owner: capability.o, ready: true };
  else {
    const { token } = capability ? { token: null } : await identity(env, request, false);
    row = await assetRow(env, token, name);
  }
  if (!row?.ready || (capability && row.owner !== capability.o)) throw new APIError(404, 'Файл не знайдено.');
  const key = `${row.owner}/${name}`;
  const head = await env.MEDIA.head(key); if (!head) throw new APIError(404, 'Файл не знайдено.');
  const headers = new Headers({ 'Accept-Ranges': 'bytes', 'X-Content-Type-Options': 'nosniff', ETag: head.httpEtag, 'Cache-Control': capability?.p ? 'public, max-age=300' : 'private, max-age=60' });
  head.writeHttpMetadata(headers); headers.set('Content-Length', String(head.size));
  if (row.content_type === 'application/octet-stream') headers.set('Content-Disposition', `attachment; filename="${name}"`);
  if (request.method === 'HEAD') return new Response(null, { headers });
  const range = request.headers.get('Range');
  if (range && !/^bytes=(?:\d+-\d*|-\d+)$/.test(range)) return new Response(null, { status: 416, headers: { 'Content-Range': `bytes */${head.size}` } });
  const object = await env.MEDIA.get(key, { range: request.headers }); if (!object) throw new APIError(404, 'Файл не знайдено.');
  if (range && object.range) {
    const offset = object.range.offset ?? Math.max(0, head.size - (object.range.suffix ?? head.size));
    const length = object.range.length ?? head.size - offset;
    headers.set('Content-Range', `bytes ${offset}-${offset + length - 1}/${head.size}`); headers.set('Content-Length', String(length));
    return new Response(object.body, { status: 206, headers });
  }
  return new Response(object.body, { headers });
}
async function uploads(env, request, name, tail, user) {
  const row = await rpc(env, user.token, 'asset_upload_status', { file_name: name });
  if (!row || row.owner !== user.id) throw new APIError(404, 'Завантаження не знайдено.');
  const key = `${user.id}/${name}`;
  if (request.method === 'GET') return json({ uploadId: row.upload_id, parts: row.parts, ready: row.ready, chunkBytes: CHUNK_BYTES });
  if (!row.upload_id) throw new APIError(409, 'Спочатку почни завантаження.');
  const upload = env.MEDIA.resumeMultipartUpload(key, row.upload_id);
  if (request.method === 'PUT' && /^parts\/\d+$/.test(tail)) {
    const number = Number(tail.split('/')[1]); const count = Math.ceil(row.bytes / CHUNK_BYTES);
    if (!Number.isInteger(number) || number < 1 || number > count || count > 10000) throw new APIError(400, 'Некоректна частина.');
    const expected = Math.min(CHUNK_BYTES, row.bytes - (number - 1) * CHUNK_BYTES);
    if (Number(request.headers.get('Content-Length')) !== expected) throw new APIError(400, 'Розмір частини не збігається.');
    const part = await upload.uploadPart(number, request.body);
    await rpc(env, user.token, 'asset_progress', { file_name: name, upload: row.upload_id, complete: false, part });
    return json(part);
  }
  if (request.method === 'POST' && tail === 'complete') {
    if (row.ready) return json({ ready: true });
    const count = Math.ceil(row.bytes / CHUNK_BYTES); const parts = row.parts.toSorted((a, b) => a.partNumber - b.partNumber);
    if (parts.length !== count || parts.some((part, index) => part.partNumber !== index + 1)) throw new APIError(409, 'Ще не всі частини завантажені.');
    await upload.complete(parts); const head = await env.MEDIA.head(key);
    if (!head || head.size !== row.bytes) throw new APIError(409, 'Перевірка розміру файлу не пройшла.');
    await rpc(env, user.token, 'asset_progress', { file_name: name, upload: row.upload_id, complete: true });
    return json({ ready: true, bytes: head.size });
  }
  throw new APIError(404, 'Маршрут не знайдено.');
}
function clientPlatform(request) {
  const platform = request.headers.get('X-Kadr-Platform')?.toLowerCase();
  return ['ios', 'android'].includes(platform) ? platform : null;
}
async function platformFeatures(env, platform) {
  // Older clients have no platform header. New clients always declare their platform.
  // This availability switch never replaces authentication or participant authorization.
  if (!platform) return { platform: 'legacy', inboxEnabled: true, revision: null };
  const rows = await database(env, '', restPath('app_features', { select: 'inbox_enabled,updated_at', platform: `eq.${platform}`, limit: 1 }));
  if (!rows[0]) throw new APIError(503, 'Feature configuration is unavailable.');
  return { platform, inboxEnabled: rows[0].inbox_enabled === true, revision: rows[0].updated_at };
}
function requireInbox(features) {
  if (!features.inboxEnabled) throw new APIError(503, 'Messaging is currently unavailable.', 'inbox_disabled');
}
async function route(request, env) {
  const url = new URL(request.url); const path = url.pathname.replace(/\/$/, '') || '/'; const method = request.method;
  if (method === 'GET' && path === '/health') return json({ service: 'kadr', apiVersion: 1, databaseConfigured: Boolean(env.SUPABASE_URL), storageConfigured: Boolean(env.MEDIA && env.ASSET_SIGNING_SECRET) });
  if (method === 'GET' && path === '/runtime') {
    const platform = url.searchParams.get('platform') ?? clientPlatform(request);
    if (!['ios','android'].includes(platform)) throw new APIError(400,'Expected ios or android platform.');
    const value=await rpc(env, '', 'runtime_configuration', {client_platform:platform});
    releasePolicies.set(`${env.SUPABASE_URL}/${platform}`,{minimum:value.policy?.minimum_version??'0.0.0',until:Date.now()+15000});
    return json(value);
  }
  if (method === 'GET' && path === '/features') {
    const platform = url.searchParams.get('platform') ?? clientPlatform(request);
    if (!['ios', 'android'].includes(platform)) throw new APIError(400, 'Expected ios or android platform.');
    return json(await platformFeatures(env, platform));
  }
  if (method === 'GET' && path === '/config') {
    const response = await fetch(`${env.SUPABASE_URL}/auth/v1/settings`, { headers: { apikey: env.SUPABASE_PUBLISHABLE_KEY } });
    const settings = response.ok ? await response.json() : {};
    return json({ apiURL: url.origin, supabaseURL: env.SUPABASE_URL, publishableKey: env.SUPABASE_PUBLISHABLE_KEY, providers: settings.external ?? {} });
  }
  const media = /^\/assets\/([^/]+)(?:\/(.*))?$/.exec(path);
  if (media) {
    if (!env.MEDIA) throw new APIError(503, 'Сховище медіа ще не активоване. Спробуй пізніше.');
    const name = fileName(decodeURIComponent(media[1])); const tail = media[2] ?? '';
    if (!tail && ['GET', 'HEAD'].includes(method)) return serveAsset(env, request, url, name);
    const user = await identity(env, request);
    if(!['GET','HEAD'].includes(method))await requireSupportedVersion(env,request);
    if (method === 'POST' && tail === 'uploads') {
      const body = await bodyJSON(request, 10000); const bytes = Number(body.bytes);
      if (!Number.isSafeInteger(bytes) || bytes < 1 || Math.ceil(bytes / CHUNK_BYTES) > 10000) throw new APIError(400, 'Некоректний розмір файлу.');
      if (typeof body.contentType !== 'string' || !/^(?:(?:video|image|audio)\/[A-Za-z0-9.+-]+|application\/octet-stream)$/.test(body.contentType)) throw new APIError(400, 'Непідтримуваний тип медіа.');
      const row = await rpc(env, user.token, 'register_asset', { file_name: name, file_bytes: bytes, mime: body.contentType });
      if (row.ready && await env.MEDIA.head(`${user.id}/${name}`)) return json({ ready: true, chunkBytes: CHUNK_BYTES });
      if (row.upload_id) return json({ uploadId: row.upload_id, parts: row.parts, ready: false, chunkBytes: CHUNK_BYTES });
      const upload = await env.MEDIA.createMultipartUpload(`${user.id}/${name}`, { httpMetadata: { contentType: body.contentType } });
      await rpc(env, user.token, 'asset_progress', { file_name: name, upload: upload.uploadId, complete: false });
      return json({ uploadId: upload.uploadId, parts: [], ready: false, chunkBytes: CHUNK_BYTES });
    }
    if (tail.startsWith('uploads')) return uploads(env, request, name, tail.replace(/^uploads\/?/, ''), user);
    throw new APIError(404, 'Маршрут не знайдено.');
  }
  const user = await identity(env, request, !['GET', 'HEAD'].includes(method));
  if(!['GET','HEAD'].includes(method)&&path!=='/governance')await requireSupportedVersion(env,request);
  if (path === '/account/access' && method === 'GET') {
    if (!user.id) throw new APIError(401,'Authentication required.');
    return json(await rpc(env,user.token,'account_governance',{command:{op:'access'}}));
  }
  if (path === '/operator/state' && method === 'GET') {
    if (!user.id) throw new APIError(401,'Authentication required.');
    return json(await rpc(env,user.token,'operator_state'));
  }
  if (path === '/governance' && method === 'POST') {
    const command = await bodyJSON(request,40000);
    if (!command || Array.isArray(command) || typeof command.op !== 'string') throw new APIError(400,'Invalid governance command.');
    return json(await rpc(env,user.token,'account_governance',{command}));
  }
  const platform = clientPlatform(request);
  const features = path === '/sync' || path.startsWith('/conversations') ? await platformFeatures(env, platform) : null;
  if (path.startsWith('/conversations')) requireInbox(features);
  if (path === '/sync' && method === 'GET') {
    const after = Number(url.searchParams.get('after') ?? '0'); if (!Number.isSafeInteger(after) || after < 0) throw new APIError(400, 'Некоректний курсор.');
    const page = await rpc(env, user.token, 'pull_sync', { after_version: after, page_size: 10 });
    if (!features.inboxEnabled) page.records = page.records.filter(record => !['message', 'messageReaction'].includes(record.resource));
    for (const record of page.records) record.payload = bytes64(encoder.encode(JSON.stringify(await decorate(env, user.token, url.origin, record.payload, record.resource, record.owner))));
    return json(page);
  }
  if (path === '/sync' && method === 'POST') {
    const batch = await bodyJSON(request);
    if (!Array.isArray(batch) || batch.length > 50) throw new APIError(400, 'Максимум 50 змін за запит.');
    if (batch.some(record => ['message', 'messageReaction'].includes(record.resource))) requireInbox(features);
    for (const record of batch) {
      if (uuid(record.owner) !== user.id || typeof record.payload !== 'string') throw new APIError(403, 'Неможливо змінити чужий акаунт.');
      try { record.payload = JSON.parse(decoder.decode(from64(record.payload))); } catch { throw new APIError(400, 'Некоректні дані синхронізації.'); }
      if (['post', 'draft'].includes(record.resource)) for (const item of record.payload.media ?? []) delete item.remoteURL;
      if (record.resource === 'message') delete record.payload.attachmentRemoteURL;
    }
    return json(await rpc(env, user.token, 'apply_sync_batch', { items: batch }));
  }
  if (path === '/me' && method === 'GET') {
    if (!user.id) throw new APIError(401, 'Увійди в акаунт.');
    const rows = await database(env, user.token, restPath('profiles', { select: 'data', id: `eq.${user.id}`, limit: 1 }));
    if (!rows[0]) throw new APIError(404, 'Створи профіль.');
    return json(await decorate(env, user.token, url.origin, rows[0].data, 'profile', user.id));
  }
  if (path === '/profiles' && method === 'POST') {
    const body = await bodyJSON(request, 2000000);
    const profile = { ...body, id: user.id, handle: String(body.handle ?? '').replace(/^@/, '').toLowerCase() };
    await rpc(env, user.token, 'apply_sync_batch', { items: [{ owner: user.id, resource: 'profile', entityID: user.id, payload: profile }] });
    return json(profile, 201);
  }
  if (path === '/users' && method === 'GET') {
    const handle = (url.searchParams.get('handle') ?? '').replace(/^@/, '').toLowerCase();
    if (!/^[a-z0-9._]{0,30}$/.test(handle)) return json([]);
    const escaped = handle.replaceAll('_', '\\_');
    const rows = await database(env, user.token, restPath('profiles', { select: 'data', handle: `ilike.${escaped}*`, order: 'handle.asc', limit: 50 }));
    return json(await Promise.all(rows.map(row => decorate(env, user.token, url.origin, row.data, 'profile', row.data.id))));
  }
  const follow = /^\/users\/([^/]+)\/follow$/.exec(path);
  if (follow && ['PUT', 'DELETE'].includes(method)) {
    const peer = uuid(follow[1]); if (peer === user.id) throw new APIError(400, 'Неможливо підписатися на себе.');
    if (method === 'PUT') await database(env, user.token, 'follows?on_conflict=owner,followed', 'POST', { owner: user.id, followed: peer });
    else await database(env, user.token, restPath('follows', { owner: `eq.${user.id}`, followed: `eq.${peer}` }), 'DELETE');
    return json({ following: method === 'PUT' });
  }
  const conversation = /^\/conversations\/([^/]+)\/messages$/.exec(path);
  if (conversation) {
    if (!user.id) throw new APIError(401, 'Увійди в акаунт.');
    const peer = uuid(conversation[1]);
    if (method === 'GET') {
      const rows = await database(env, user.token, restPath('messages', { select: 'data,owner', or: `(and(owner.eq.${user.id},recipient.eq.${peer}),and(owner.eq.${peer},recipient.eq.${user.id}))`, order: 'created_at.desc,id.desc', limit: 100 }));
      const reactions = rows.length ? await database(env, user.token, restPath('message_reactions', { select: 'owner,message_id,emoji', message_id: `in.(${rows.map(row => uuid(row.data.id)).join(',')})` })) : [];
      const grouped = new Map();
      for (const row of reactions) { const values = grouped.get(row.message_id) ?? {}; values[row.owner.toUpperCase()] = row.emoji; grouped.set(row.message_id, values); }
      return json(await Promise.all(rows.reverse().map(row => decorate(env, user.token, url.origin, { ...row.data, reactions: grouped.get(row.data.id) ?? {} }, 'message', row.owner))));
    }
    if (method === 'POST') {
      const body = await bodyJSON(request, 50000); const id = uuid(body.id);
      const result = await rpc(env, user.token, 'send_chat_message', { peer, message: { ...body, id } });
      if (!result?.message) throw new APIError(503, 'Message acknowledgement unavailable');
      return json(await decorate(env, user.token, url.origin, result.message, 'message', user.id), result.created ? 201 : 200);
    }
  }
  if (path === '/conversations' && method === 'GET') {
    if (!user.id) throw new APIError(401, 'Увійди в акаунт.');
    const rows = await database(env, user.token, restPath('messages', { select: 'data,owner,recipient', order: 'created_at.desc', limit: 1000 }));
    const latest = new Map();
    for (const row of rows) { const peer = row.owner === user.id ? row.recipient : row.owner; if (!latest.has(peer)) latest.set(peer, row); }
    if (!latest.size) return json([]);
    const profiles = await database(env, user.token, restPath('profiles', { select: 'data', id: `in.(${[...latest.keys()].join(',')})` }));
    return json(await Promise.all(profiles.map(async ({ data }) => ({ profile: await decorate(env, user.token, url.origin, data, 'profile', data.id), lastMessage: await decorate(env, user.token, url.origin, latest.get(data.id).data, 'message', latest.get(data.id).owner) }))));
  }
  throw new APIError(404, 'Маршрут не знайдено.');
}
export default {
  async fetch(request, env) {
    const suppliedID = request.headers.get("X-Kadr-Request-ID");
    const requestId = suppliedID && UUID.test(suppliedID) ? suppliedID.toLowerCase() : crypto.randomUUID();
    try {
      if (request.method === 'OPTIONS') return new Response(null, { status: 204, headers: { Allow: 'GET, HEAD, POST, PUT, DELETE, OPTIONS' } });
      const response = await route(request, env);
      response.headers.set('X-Content-Type-Options', 'nosniff');
      response.headers.set('X-Kadr-Request-ID', requestId);
      return response;
    } catch (error) {
      if (!(error instanceof APIError)) console.error('request_failed', { requestId, name: error?.name, method: request.method, route: new URL(request.url).pathname.split('/')[1] });
      return errorResponse(error, requestId);
    }
  }
};
